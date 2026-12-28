#!/usr/bin/env -S uv run
# /// script
# requires-python = ">=3.11,<3.13"
# dependencies = [
#   "numpy",
#   "requests",
#   "tensorflow>=2.16",
#   "tensorflow-hub>=0.16",
#   "setuptools<81",  # tensorflow-hub imports pkg_resources, removed in newer setuptools
#   "faster-whisper",
# ]
# ///
"""Measure the crowd noise and banter between songs, for splitting into Banter tracks.

Issue https://github.com/jcraigk/phishin/issues/469. Many song tracks carry long
stretches of crowd noise, tuning and stage talk at their start or end, which
inflates song durations. This scans every break between consecutive tracks in a
set: the trailing non-music of track A plus the leading non-music of track B,
measured with the YAMNet detector from audio_edge_analysis.py. Nothing is
modified. Each break, each track's music bounds, and per-edge frame data are
saved so the threshold report (--report) can be rebuilt without rescanning.

Usage (normally via the rake tasks):
  uv run scripts/audio_banter_split_analysis.py --show 1997-11-22 --out-dir data/banter_split
  uv run scripts/audio_banter_split_analysis.py --year 1997 --out-dir data/banter_split
  uv run scripts/audio_banter_split_analysis.py --report data/banter_split

Requires ffmpeg on PATH.
"""

import html
import importlib.util
import itertools
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np
import requests

SCRIPTS_DIR = Path(__file__).resolve().parent
EDGE_SCRIPT = SCRIPTS_DIR / "audio_edge_analysis.py"

THRESHOLDS = (15.0, 20.0, 25.0)
BANTER_NEIGHBOR_MIN_S = 3.0
NEAR_MISS_GAP_S = 15.0
MIN_SIDE_S = 1.0
SPEECH_ONLY_FRACTION = 0.7
NARRATION_ONSET_SLACK_S = 5.0
NONSONG_TITLES = {"Banter", "Intro", "Outro", "Interview"}
SKIPPED_SETS = {"Soundcheck"}
# Songs whose spoken opening is the song itself, not stage banter.
NARRATED_SLUGS = {
    "harpua",
    "colonel-forbins-ascent",
    "the-lizards",
    "icculus",
    "the-man-who-stepped-into-yesterday",
}


def load_edge_module():
    if "audio_edge_analysis" in sys.modules:
        return sys.modules["audio_edge_analysis"]
    spec = importlib.util.spec_from_file_location("audio_edge_analysis", EDGE_SCRIPT)
    module = importlib.util.module_from_spec(spec)
    sys.modules["audio_edge_analysis"] = module
    spec.loader.exec_module(module)
    return module


aea = load_edge_module()


@dataclass
class TrackInfo:
    id: int
    date: str
    set_name: str
    position: int
    title: str
    slug: str
    duration_s: float
    mp3_url: str
    song_titles: list = field(default_factory=list)
    song_slugs: list = field(default_factory=list)
    tags: list = field(default_factory=list)  # API track_tags: name, starts_at_second, notes, ...


@dataclass
class Edge:
    track_id: int
    edge: str  # "leading" or "trailing"
    run_s: float  # contiguous non-music anchored at the edge
    boundary_s: float  # where the music starts (leading) or ends (trailing)
    region: list  # [start_s, end_s] of the run in track time, [] when there is none
    character: dict
    banter: list = field(default_factory=list)  # whisper segments {start, end, text}
    near_miss: dict | None = None  # {gap_s, extra_run_s}: more non-music just past a short music-like stretch
    music_run_s: float | None = None  # Banter tracks only: music held at this edge


@dataclass
class Break:
    date: str
    set_name: str
    kind: str  # "joint" or "set_edge"
    a: TrackInfo | None  # track before the break
    b: TrackInfo | None  # track after the break
    tail_s: float  # non-music at the end of A that would move
    head_s: float  # non-music at the start of B that would move
    break_s: float
    placement: str  # "tail", "head", "spanning" or "none"
    character: str  # "crowd_only", "speech_only" or "crowd_speech"
    speech_s: float
    transcript: str
    neighbor: str | None  # lowercase non-song title on the other side of the break
    narrated: bool
    banter_tags: list
    near_miss: dict | None
    neighbor_music_s: float | None
    a_cut_s: float | None  # where A's music ends
    b_cut_s: float | None  # where B's music starts


def is_nonsong(track):
    """The lowercase non-song title when every song on the track is one, else None."""
    if track is None or not track.song_titles:
        return None
    if all(t in NONSONG_TITLES for t in track.song_titles):
        return track.song_titles[0].lower()
    return None


def _narrated(track, head_edge):
    if not head_edge.banter:
        return False
    if any(slug in NARRATED_SLUGS for slug in track.song_slugs):
        return True
    return any(
        t.get("name") == "Narration" and t.get("starts_at_second") is not None
        and t["starts_at_second"] <= head_edge.run_s + NARRATION_ONSET_SLACK_S
        for t in track.tags
    )


def _banter_tags_in(track, region):
    if not region:
        return []
    lo, hi = region
    return [
        {"track_id": track.id, "starts_at_second": t["starts_at_second"], "notes": t.get("notes")}
        for t in track.tags
        if t.get("name") == "Banter" and t.get("starts_at_second") is not None
        and lo <= t["starts_at_second"] <= hi
    ]


def _placement(tail_s, head_s):
    tail, head = tail_s >= MIN_SIDE_S, head_s >= MIN_SIDE_S
    if tail and head:
        return "spanning"
    if tail:
        return "tail"
    if head:
        return "head"
    return "none"


def _character(segments, break_s):
    if not segments:
        return "crowd_only", 0.0
    speech_s = sum(s["end"] - s["start"] for s in segments)
    if break_s > 0 and speech_s >= SPEECH_ONLY_FRACTION * break_s:
        return "speech_only", speech_s
    return "crowd_speech", speech_s


def make_break(kind, a, b, edges):
    """One break between A's end and B's start; either side may be absent at a set edge."""
    a_nonsong, b_nonsong = is_nonsong(a), is_nonsong(b)
    tail_edge = edges.get((a.id, "trailing")) if a and not a_nonsong else None
    head_edge = edges.get((b.id, "leading")) if b and not b_nonsong else None
    tail_s = tail_edge.run_s if tail_edge else 0.0
    head_s = head_edge.run_s if head_edge else 0.0
    break_s = round(tail_s + head_s, 2)

    neighbor = a_nonsong or b_nonsong
    neighbor_music_s = None
    if a_nonsong and edges.get((a.id, "trailing")):
        neighbor_music_s = edges[(a.id, "trailing")].music_run_s
    elif b_nonsong and edges.get((b.id, "leading")):
        neighbor_music_s = edges[(b.id, "leading")].music_run_s

    sides = [e for e in (tail_edge, head_edge) if e]
    segments = [s for e in sides for s in e.banter]
    character, speech_s = _character(segments, break_s)
    near = {e.edge: e.near_miss for e in sides if e.near_miss}

    banter_tags = []
    if tail_edge:
        banter_tags += _banter_tags_in(a, tail_edge.region)
    if head_edge:
        banter_tags += _banter_tags_in(b, head_edge.region)

    track = a or b
    return Break(
        date=track.date,
        set_name=track.set_name,
        kind=kind,
        a=a,
        b=b,
        tail_s=tail_s,
        head_s=head_s,
        break_s=break_s,
        placement=_placement(tail_s, head_s),
        character=character,
        speech_s=round(speech_s, 1),
        transcript=" ".join(s["text"] for s in segments),
        neighbor=neighbor,
        narrated=bool(head_edge and _narrated(b, head_edge)),
        banter_tags=banter_tags,
        near_miss=near or None,
        neighbor_music_s=neighbor_music_s,
        a_cut_s=tail_edge.boundary_s if tail_edge else None,
        b_cut_s=head_edge.boundary_s if head_edge else None,
    )


def build_breaks(sets, edges):
    """Every break in a show: set-edge leads and tails, and each within-set joint."""
    breaks = []
    for set_name, tracks in sets.items():
        if set_name in SKIPPED_SETS or not tracks:
            continue
        breaks.append(make_break("set_edge", None, tracks[0], edges))
        for a, b in itertools.pairwise(tracks):
            breaks.append(make_break("joint", a, b, edges))
        breaks.append(make_break("set_edge", tracks[-1], None, edges))
    return breaks


# ---------------------------------------------------------------------------
# Threshold report


HISTOGRAM_BINS = [(0, 1), (1, 3), (3, 5), (5, 10), (10, 15), (15, 30), (30, 60), (60, None)]
SAMPLES_PER_BUCKET = 10
# YAMNet reads quiet singing as speech and crowd, so runs on these songs, or
# covering this much of any track, are probably the performance itself.
SUSPECT_FRACTION = 0.4
QUIET_SLUGS = aea.A_CAPPELLA_SLUGS | {"lengthwise"}
TALK_MIN_WORDS = 8  # distinct words, so a repeated chant doesn't count as talk
# Whole sentences whisper invents over crowd noise, learned from video captions.
INVENTED_SENTENCE = re.compile(
    r"\bthank(s| you)\b.*\bfor watching\b|\bsubscribe\b|\bin the next (video|one)\b"
    r"|\bend of (this|the) video\b|\benjoyed (this|the) video\b|^(cheers|cheering) and applause$")
FILLER_WORDS = {"a", "ah", "ha", "hey", "i", "oh", "ooh", "whoa", "whoo", "woo", "woohoo", "wooo",
                "x", "yay", "yeah", "you"}


def threshold_key(threshold):
    return str(int(threshold)) if float(threshold).is_integer() else str(threshold)


def qualifies(brk, threshold):
    if brk["neighbor"] == "banter":
        return brk["break_s"] >= BANTER_NEIGHBOR_MIN_S
    return brk["break_s"] >= threshold and brk["placement"] != "none"


def _suspect_run(title, run_s, duration_s, side):
    """Whether a run at a track's end ("tail") or start ("head") is probably the song itself."""
    if run_s < MIN_SIDE_S:
        return False
    song = title.split(" > ")[-1 if side == "tail" else 0]
    slug = re.sub(r"[^a-z0-9]+", "-", re.sub(r"['\u2019]", "", song.lower())).strip("-")
    return slug in QUIET_SLUGS or run_s >= SUSPECT_FRACTION * duration_s


def is_suspect(brk):
    return any(
        track and _suspect_run(track["title"], brk[f"{side}_s"], track["duration_s"], side)
        for track, side in ((brk["a"], "tail"), (brk["b"], "head")))


def speech_level(transcript):
    """ "talk", "few_words" or "crowd_only", ignoring what whisper invents over crowd noise."""
    words = set()
    for sentence in re.split(r"[.!?]+", re.sub(r"\[[^\]]*\]", " ", transcript.lower())):
        text = " ".join(re.findall(r"[a-z0-9']+", sentence))
        if not INVENTED_SENTENCE.search(text):
            words.update(text.split())
    words -= FILLER_WORDS
    if len(words) >= TALK_MIN_WORDS:
        return "talk"
    return "few_words" if words else "crowd_only"


def bucket(brk):
    if brk["narrated"]:
        return "narrated"
    if is_suspect(brk):
        return "suspect"
    if brk["neighbor"] == "banter":
        return "merge_banter"
    if brk["neighbor"]:
        return f"next_to_{brk['neighbor']}"
    if brk["kind"] == "set_edge":
        return "set_edge"
    return "joint"


def _near_miss_qualifies(brk, threshold):
    if not brk.get("near_miss") or qualifies(brk, threshold):
        return False
    extra = sum(n["extra_run_s"] for n in brk["near_miss"].values())
    return brk["break_s"] + extra >= threshold


def _tally(items, key):
    counts = {}
    for item in items:
        k = key(item)
        counts[k] = counts.get(k, 0) + 1
    return counts


def _minutes(breaks):
    return round(sum(b["break_s"] for b in breaks) / 60, 1)


def summarize(breaks, thresholds=THRESHOLDS):
    banter_music = sum(
        1 for b in breaks
        if b.get("neighbor_music_s") is not None and b["neighbor_music_s"] >= BANTER_NEIGHBOR_MIN_S)
    out = {}
    for threshold in thresholds:
        qualifying = [b for b in breaks if qualifies(b, threshold)]
        suspects = [b for b in qualifying if bucket(b) == "suspect"]
        hits = [b for b in qualifying if bucket(b) != "suspect"]
        plain = [b for b in hits if not b["narrated"]]
        by_level = {}
        for b in plain:
            by_level.setdefault(speech_level(b["transcript"]), []).append(b)
        samples = {}
        for b in sorted(qualifying, key=lambda b: -b["break_s"]):
            group = samples.setdefault(bucket(b), [])
            if len(group) < SAMPLES_PER_BUCKET:
                group.append(b)
        out[threshold_key(threshold)] = {
            "breaks": len(hits),
            "shows": len({b["date"] for b in hits}),
            "minutes_moved": _minutes(hits),
            "suspects": len(suspects),
            "suspect_minutes": _minutes(suspects),
            "by_bucket": _tally(hits, bucket),
            "by_speech": {level: len(group) for level, group in by_level.items()},
            "minutes_by_speech": {level: _minutes(group) for level, group in by_level.items()},
            "by_placement": _tally(plain, lambda b: b["placement"]),
            "near_misses": sum(
                1 for b in breaks if _near_miss_qualifies(b, threshold) and not is_suspect(b)),
            "banter_edges_with_music": banter_music,
            "samples": samples,
        }
    return out


def _bin_label(lo, hi):
    return f"[{lo},{'inf' if hi is None else hi})"


def summarize_music(tracks, thresholds=THRESHOLDS):
    measured = [t for t in tracks if not t.get("nonsong")]
    songs = [t for t in measured if not (
        _suspect_run(t["title"], t["lead_run_s"], t["duration_s"], "head")
        or _suspect_run(t["title"], t["tail_run_s"], t["duration_s"], "tail"))]
    runs = [r for t in songs for r in (t["lead_run_s"], t["tail_run_s"])]
    histogram = {_bin_label(lo, hi): 0 for lo, hi in HISTOGRAM_BINS}
    for r in runs:
        for lo, hi in HISTOGRAM_BINS:
            if r >= lo and (hi is None or r < hi):
                histogram[_bin_label(lo, hi)] += 1
                break
    return {
        "tracks": len(songs),
        "suspect_tracks": len(measured) - len(songs),
        "nonmusic_min": round(sum(runs) / 60, 1),
        "nonmusic_below_min": {
            threshold_key(t): round(sum(r for r in runs if r < t) / 60, 2) for t in thresholds},
        "edge_histogram": histogram,
    }


def _esc(value):
    return html.escape(str(value))


def _side_link(side, cut_s):
    if not side:
        return "<i>set edge</i>"
    label = f"{side['position']}. {side['title']}"
    cut = f" <span class=cut>@{aea.fmt_ts(cut_s)}</span>" if cut_s is not None else ""
    return f"<a href='{_esc(side.get('share_url', ''))}'>{_esc(label)}</a>{cut}"


def _counts_table(title, counts):
    rows = "".join(f"<tr><td>{_esc(k)}</td><td>{v}</td></tr>"
                   for k, v in sorted(counts.items(), key=lambda kv: -kv[1]))
    return f"<table><caption>{_esc(title)}</caption>{rows}</table>"


def _threshold_section(key, s):
    samples = []
    for name, group in s["samples"].items():
        rows = "".join(
            f"<tr><td>{_esc(b['date'])}</td><td>{_side_link(b['a'], b['a_cut_s'])}</td>"
            f"<td>{_side_link(b['b'], b['b_cut_s'])}</td><td>{b['break_s']:.1f}s</td>"
            f"<td>{b['tail_s']:.1f} + {b['head_s']:.1f}</td><td>{speech_level(b['transcript'])}</td>"
            f"<td>{_esc(b['transcript'][:120])}</td></tr>"
            for b in group)
        samples.append(
            f"<h4>{_esc(name)}</h4><table class=samples><tr><th>Date</th><th>Before</th>"
            f"<th>After</th><th>Break</th><th>Tail + head</th><th>Speech</th>"
            f"<th>Transcript</th></tr>{rows}</table>")
    return (
        f"<section><h2>Minimum {key}s</h2>"
        f"<p><b>{s['breaks']}</b> breaks in <b>{s['shows']}</b> shows, "
        f"<b>{s['minutes_moved']}</b> minutes out of song tracks. "
        f"Near misses: {s['near_misses']}. Banter tracks with music at an edge: "
        f"{s['banter_edges_with_music']}.</p>"
        f"<p>Left out: <b>{s['suspects']}</b> suspect breaks ({s['suspect_minutes']} minutes), where the "
        f"run is probably a quiet song rather than crowd noise.</p>"
        f"<div class=grid>{_counts_table('By bucket', s['by_bucket'])}"
        f"{_counts_table('By speech', s['by_speech'])}"
        f"{_counts_table('Minutes by speech', s['minutes_by_speech'])}"
        f"{_counts_table('By placement', s['by_placement'])}</div>"
        f"{''.join(samples)}</section>")


def _music_section(m):
    below = "".join(f"<li>under {_esc(k)}s: {v} min</li>" for k, v in m["nonmusic_below_min"].items())
    return (
        f"<section><h2>Music duration</h2><p>{m['tracks']} song tracks carry "
        f"<b>{m['nonmusic_min']}</b> minutes of non-music on their edges "
        f"({m['suspect_tracks']} suspect tracks left out). "
        f"Edge runs shorter than each minimum, which splitting would leave in place:</p>"
        f"<ul>{below}</ul>{_counts_table('Edge run length (s)', m['edge_histogram'])}</section>")


REPORT_CSS = """
body { font-family: sans-serif; margin: 2em; color: #222; }
table { border-collapse: collapse; margin: 0.5em 1em 1em 0; }
td, th { border: 1px solid #ccc; padding: 2px 6px; font-size: 13px; text-align: left; }
caption { font-weight: bold; text-align: left; }
.grid { display: flex; flex-wrap: wrap; }
.cut { color: #888; }
"""


def write_report(out_dir, summary):
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "summary.json").write_text(json.dumps(summary, indent=2))
    sections = "".join(_threshold_section(k, s) for k, s in summary["breaks"].items())
    page = (
        "<!doctype html><html><head><meta charset=utf-8><title>Banter split report</title>"
        f"<style>{REPORT_CSS}</style></head><body><h1>Banter split report (#469)</h1>"
        f"{sections}{_music_section(summary['music'])}</body></html>")
    (out_dir / "report.html").write_text(page)


# ---------------------------------------------------------------------------
# Audio measurement


FRAME_EXTRA_CLASSES = [
    "Guitar", "Electric guitar", "Bass guitar", "Plucked string instrument", "Drum", "Drum kit",
    "Snare drum", "Cymbal", "Keyboard (musical)", "Piano", "Organ", "Synthesizer", "Tuning fork",
    "Silence",
]
TRANSCRIBE_MARGIN_S = 3.0
DECODE_RETRIES = 2


class SplitYamnet:
    """YAMNet with the class names saved beside each edge's frames."""

    def __init__(self):
        inner = aea.Yamnet()
        missing = [n for n in FRAME_EXTRA_CLASSES if n not in inner.class_names]
        if missing:
            raise SystemExit(f"YAMNet has no class named {missing}")
        self.inner = inner
        self.music_idx = inner.music_idx
        self.crowd_idx = inner.crowd_idx
        self.speech_idx = inner.speech_idx
        self.class_names = inner.class_names

    def scores(self, waveform):
        return self.inner.scores(waveform)


def _decode(decode, source, start_s, dur_s):
    for _ in range(DECODE_RETRIES):
        waveform = decode(source, start_s, dur_s)
        if len(waveform):
            return waveform
    raise RuntimeError(f"ffmpeg decoded nothing from {source} at {start_s:.1f}s")


def _window_frames(yamnet, source, duration_s, edge, window_s, decode):
    offset_s = 0.0 if edge == "leading" else duration_s - window_s
    waveform = _decode(decode, source, offset_s, window_s)
    scores = yamnet.scores(waveform)
    n = len(scores)
    return {
        "offset_s": offset_s,
        "hop_s": aea.FRAME_HOP_S,
        "window_s": window_s,
        "music": scores[:, yamnet.music_idx],
        "crowd": scores[:, yamnet.crowd_idx].max(axis=1),
        "speech": scores[:, yamnet.speech_idx].max(axis=1),
        "rms_db": aea.frame_rms_db(waveform, n),
        "scores": scores,
    }


def measure_edge(yamnet, source, duration_s, edge, args, decode=None, grow=True):
    """Measure one edge, widening the window until the run ends inside it.

    Returns the Edge (no transcript yet) and the frame arrays of the final window.
    """
    decode = decode or aea.decode_segment
    window_s = min(args.window, duration_s)
    while True:
        frames = _window_frames(yamnet, source, duration_s, edge, window_s, decode)
        music_sm = aea.median_smooth(frames["music"], k=5)
        run = aea.measure_run(music_sm, frames["crowd"], frames["speech"], frames["rms_db"], edge,
                              frames["offset_s"], duration_s, args.music_threshold,
                              args.ring_threshold, music_raw=frames["music"])
        whole_window = len(run.run_frames) == len(music_sm)
        if not (grow and whole_window and window_s < duration_s):
            break
        window_s = min(window_s * 2, duration_s)
    edge_result = Edge(
        track_id=None,
        edge=edge,
        run_s=round(run.run_s, 2),
        boundary_s=round(run.boundary_s, 2),
        region=[round(t, 2) for t in run.region],
        character=run.character,
        near_miss=near_miss(music_sm, edge, run.run_frames, aea.FRAME_HOP_S,
                            threshold=args.music_threshold),
        music_run_s=None,
    )
    frames["music_sm"] = music_sm
    return edge_result, frames


def near_miss(music_sm, edge, run_frames, hop_s, gap_s=NEAR_MISS_GAP_S, threshold=0.2):
    """More non-music just past a short music-like stretch beyond the edge run."""
    n = len(music_sm)
    step = 1 if edge == "leading" else -1
    if run_frames:
        start = run_frames[-1] + step
    else:
        start = 0 if edge == "leading" else n - 1
    gap_frames = round(gap_s / hop_s)
    for k in range(gap_frames + 1):
        j = start + step * k
        if j < 0 or j >= n:
            return None
        if music_sm[j] < threshold:
            break
    else:
        return None
    if k == 0:
        return None
    rest = music_sm[j:] if edge == "leading" else music_sm[:j + 1]
    m = len(rest)
    extra = aea.measure_run(rest, np.zeros(m), np.zeros(m), np.zeros(m), edge, 0.0, m * hop_s,
                            threshold, 0.0)
    if extra.run_s < MIN_SIDE_S:
        return None
    return {"gap_s": round(k * hop_s, 1), "extra_run_s": round(extra.run_s, 1)}


def music_edge_run(music_sm, edge, hop_s, threshold):
    """Seconds of music held at the very edge (a count-in left on a Banter track)."""
    order = range(len(music_sm)) if edge == "leading" else range(len(music_sm) - 1, -1, -1)
    count = 0
    for i in order:
        if music_sm[i] < threshold:
            break
        count += 1
    return round(count * hop_s, 2)


def save_frames(frames_dir, track_id, edge, frames):
    frames_dir = Path(frames_dir)
    frames_dir.mkdir(parents=True, exist_ok=True)
    path = frames_dir / f"{track_id}_{edge}.npz"
    arrays = {k: np.asarray(frames[k], dtype=np.float16)
              for k in ("music", "crowd", "speech", "rms_db")}
    arrays["scores"] = np.asarray(frames["scores"], dtype=np.float16)
    np.savez_compressed(path, offset_s=frames["offset_s"], hop_s=frames["hop_s"],
                        window_s=frames["window_s"], **arrays)
    return path


def track_music(track, leading, trailing):
    nonsong = is_nonsong(track)
    if nonsong:
        music_s = (leading.music_run_s or 0.0) + (trailing.music_run_s or 0.0)
        start, end = 0.0, track.duration_s
    else:
        start = leading.boundary_s if leading.run_s else 0.0
        end = trailing.boundary_s if trailing.run_s else track.duration_s
        music_s = max(end - start, 0.0)
    return {
        "track_id": track.id,
        "date": track.date,
        "position": track.position,
        "title": track.title,
        "duration_s": track.duration_s,
        "music_start_s": round(start, 2),
        "music_end_s": round(end, 2),
        "music_s": round(music_s, 2),
        "lead_run_s": leading.run_s,
        "tail_run_s": trailing.run_s,
        "nonsong": nonsong,
    }


# ---------------------------------------------------------------------------
# Show and year scans


def fetch_show(date):
    resp = requests.get(f"{aea.API_BASE}/shows/{date}", timeout=30)
    resp.raise_for_status()
    return resp.json()


def show_sets(show):
    """Tracks with audio grouped by set, in position order, skipped sets left out."""
    sets = {}
    for t in sorted(show["tracks"], key=lambda t: t["position"]):
        if t["set_name"] in SKIPPED_SETS or not t.get("mp3_url"):
            continue
        songs = t.get("songs") or []
        sets.setdefault(t["set_name"], []).append(TrackInfo(
            id=t["id"],
            date=show.get("date") or t.get("show_date"),
            set_name=t["set_name"],
            position=t["position"],
            title=t["title"],
            slug=t.get("slug") or "",
            duration_s=t["duration"] / 1000.0,
            mp3_url=t["mp3_url"],
            song_titles=[s["title"] for s in songs],
            song_slugs=[s.get("slug", "") for s in songs],
            tags=t.get("tags") or [],
        ))
    return sets


def share_url(track):
    return f"{aea.SITE_BASE}/{track.date}/{track.slug}" if track.slug else ""


def side_dict(track):
    if track is None:
        return None
    return {"id": track.id, "position": track.position, "title": track.title, "slug": track.slug,
            "duration_s": track.duration_s, "share_url": share_url(track)}


def break_to_dict(brk):
    out = {k: v for k, v in vars(brk).items() if k not in ("a", "b")}
    out["a"] = side_dict(brk.a)
    out["b"] = side_dict(brk.b)
    return out


def needs_transcript(brk):
    if brk.neighbor == "banter":
        return brk.break_s >= BANTER_NEIGHBOR_MIN_S
    return brk.placement != "none" and brk.break_s >= min(THRESHOLDS)


# Whisper's stock captions on crowd noise, on top of the edge script's list.
STOCK_CAPTIONS = {"thank you for watching", "thanks for watching", "please subscribe", "you"}


def drop_hallucinations(segments):
    """Remove captions whisper invents on crowd noise.

    Stock sign-offs, the edge script's sound-word list, and all-caps sound
    tags ("BELL RINGING") are not stage talk.
    """
    kept = []
    for seg in segments:
        letters = re.sub(r"[^A-Za-z ]", "", seg["text"]).strip()
        words = letters.lower()
        if words in STOCK_CAPTIONS or words in aea.HALLUCINATED_CAPTIONS:
            continue
        if len(letters.replace(" ", "")) > 2 and letters.isupper():
            continue
        kept.append(seg)
    return kept


def transcribe_edge(banter_finder, source, track, edge, decode):
    lo = max(0.0, edge.region[0] - TRANSCRIBE_MARGIN_S)
    hi = min(track.duration_s, edge.region[1] + TRANSCRIBE_MARGIN_S)
    waveform = _decode(decode, source, lo, hi - lo)
    edge.banter = drop_hallucinations(banter_finder.find(waveform, lo))


def scan_show(date, yamnet, banter_finder, args, frames_dir=None, fetch=None, decode=None):
    decode = decode or aea.decode_segment
    sets = show_sets((fetch or fetch_show)(date))
    storage = [*aea.STORAGE_CANDIDATES, *(Path(d) for d in getattr(args, "storage_dir", []) or [])]
    sources, edges = {}, {}
    tracks = [t for ts in sets.values() for t in ts]
    for track in tracks:
        source = aea.local_blob_path(track.mp3_url, storage) or track.mp3_url
        sources[track.id] = source
        nonsong = is_nonsong(track)
        for side in ("leading", "trailing"):
            edge, frames = measure_edge(yamnet, source, track.duration_s, side, args,
                                        decode=decode, grow=not nonsong)
            edge.track_id = track.id
            if nonsong:
                edge.music_run_s = music_edge_run(frames["music_sm"], side, aea.FRAME_HOP_S,
                                                  args.music_threshold)
            edges[(track.id, side)] = edge
            if frames_dir and getattr(args, "frames", True):
                save_frames(frames_dir, track.id, side, frames)

    breaks = build_breaks(sets, edges)
    if banter_finder:
        by_id = {t.id: t for t in tracks}
        for brk in breaks:
            if not needs_transcript(brk):
                continue
            for track, side in ((brk.a, "trailing"), (brk.b, "leading")):
                if track is None or is_nonsong(track):
                    continue
                edge = edges[(track.id, side)]
                if edge.run_s >= MIN_SIDE_S and not edge.banter:
                    transcribe_edge(banter_finder, sources[track.id], by_id[track.id], edge, decode)
        breaks = build_breaks(sets, edges)

    return {
        "breaks": [break_to_dict(b) for b in breaks],
        "tracks": [track_music(t, edges[(t.id, "leading")], edges[(t.id, "trailing")])
                   for t in tracks],
    }


def _write_json_atomic(path, data):
    tmp = path.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(data))
    tmp.replace(path)


def scan_year(year, out_dir, args, scan_fn=None, dates=None, models=None):
    """Scan a year's shows into <out_dir>/<year>/report.json, resuming where it stopped."""
    scan_fn = scan_fn or scan_show
    year_dir = Path(out_dir) / str(year)
    year_dir.mkdir(parents=True, exist_ok=True)
    path = year_dir / "report.json"
    report = json.loads(path.read_text()) if path.exists() else {}
    for key, empty in (("shows_done", []), ("breaks", []), ("tracks", []), ("failed", {})):
        report.setdefault(key, empty)
    yamnet, finder = models if models else (SplitYamnet(), aea.LazyBanterFinder())
    if getattr(yamnet, "class_names", None):
        (year_dir / "frames").mkdir(exist_ok=True)
        _write_json_atomic(year_dir / "frames" / "class_names.json", list(yamnet.class_names))
    dates = dates if dates is not None else aea.fetch_year_dates(year)
    for date in dates:
        if date in report["shows_done"]:
            continue
        print(f"{date} scanning", file=sys.stderr, flush=True)
        try:
            result = scan_fn(date, yamnet, finder, args, frames_dir=year_dir / "frames")
        except Exception as e:  # noqa: BLE001 - one bad show must not stop a year's scan
            report["failed"][date] = f"{type(e).__name__}: {e}"
            print(f"{date} FAILED: {report['failed'][date]}", file=sys.stderr, flush=True)
        else:
            report["breaks"].extend(result["breaks"])
            report["tracks"].extend(result["tracks"])
            report["shows_done"].append(date)
            report["failed"].pop(date, None)
            print(f"{date} done: {len(result['breaks'])} breaks", file=sys.stderr, flush=True)
        _write_json_atomic(path, report)
    return report


def load_reports(root):
    breaks, tracks = [], []
    for path in sorted(Path(root).glob("*/report.json")):
        data = json.loads(path.read_text())
        breaks.extend(data.get("breaks", []))
        tracks.extend(data.get("tracks", []))
    return breaks, tracks


def build_report(root):
    breaks, tracks = load_reports(root)
    summary = {"breaks": summarize(breaks), "music": summarize_music(tracks)}
    write_report(root, summary)
    print(f"Report: {Path(root) / 'report.html'}", file=sys.stderr)
    return summary


def main(argv=None):
    import argparse
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    target = p.add_mutually_exclusive_group(required=True)
    target.add_argument("--show", metavar="YYYY-MM-DD")
    target.add_argument("--year", type=int)
    target.add_argument("--report", type=Path, metavar="DIR",
                        help="build summary.json and report.html from <DIR>/*/report.json")
    p.add_argument("--out-dir", type=Path, default=Path("data/banter_split"))
    p.add_argument("--window", type=float, default=60.0,
                   help="seconds decoded at each edge to start with; doubles while a run fills it")
    p.add_argument("--music-threshold", type=float, default=0.2)
    p.add_argument("--ring-threshold", type=float, default=0.1)
    p.add_argument("--frames", action=argparse.BooleanOptionalAction, default=True,
                   help="save per-edge frame data (default: on)")
    p.add_argument("--storage-dir", action="append", default=[],
                   help="extra Active Storage root to read blobs from before the URL (repeatable)")
    args = p.parse_args(argv)

    if args.report:
        build_report(args.report)
    elif args.show:
        scan_year(int(args.show[:4]), args.out_dir, args, dates=[args.show])
    else:
        scan_year(args.year, args.out_dir, args)


if __name__ == "__main__":
    main()
