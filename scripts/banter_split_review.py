#!/usr/bin/env -S uv run
# /// script
# requires-python = ">=3.11,<3.13"
# dependencies = ["numpy", "requests"]
# ///
"""Review page for splitting stage talk into Banter tracks (#469).

Picks the breaks worth a listen from a finished banter split scan: stage talk
of 15s or more, suspect breaks that also hold talk, and song audio stuck beside
an existing Banter track. Nothing is modified. Decisions are made in the page,
saved in the browser as they are made, and exported as approved.json.

Rendering reads the track audio and the scan's saved frames, so run it where
both are on disk (the prod server), then copy the output folder back.

Usage:
  scripts/banter_split_review.py --render data/banter_split --out data/banter_split/review
  scripts/banter_split_review.py --page data/banter_split/review
"""

import argparse
import importlib.util
import json
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

SCRIPTS_DIR = Path(__file__).resolve().parent
TEMPLATE = SCRIPTS_DIR / "banter_split_review.html"
THRESHOLD_S = 15.0
CONTEXT_S = 15.0  # song audio kept on each side of the break
CURVE_HOP_S = 0.5
DURATION_TOLERANCE_S = 0.1


def load(name):
    if name in sys.modules:
        return sys.modules[name]
    spec = importlib.util.spec_from_file_location(name, SCRIPTS_DIR / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


bsa = load("audio_banter_split_analysis")
aea = bsa.aea


def section(brk):
    """The page section a break belongs in, or None when it isn't up for review."""
    if not bsa.qualifies(brk, THRESHOLD_S) or brk["narrated"]:
        return None
    plan = clip_plan(brk)
    if plan["end"] - plan["start"] < bsa.MIN_SIDE_S:
        return None
    bucket = bsa.bucket(brk)
    if bucket == "merge_banter":
        return "merge"
    if bsa.speech_level(brk["transcript"]) != "talk":
        return None
    return "suspect" if bucket == "suspect" else "talk"


def item_id(brk):
    a, b = brk["a"], brk["b"]
    return f"{a['id'] if a else 'start'}_{b['id'] if b else 'end'}"


def clip_plan(brk):
    """What the clip holds (a_from and b_to, in track time) and the cuts, in clip time."""
    a, b = brk["a"], brk["b"]
    tail_moves, head_moves = brk["tail_s"] >= bsa.MIN_SIDE_S, brk["head_s"] >= bsa.MIN_SIDE_S
    a_from = b_to = None
    start = joint = end = 0.0
    if a:
        a_cut = min(brk["a_cut_s"], a["duration_s"]) if tail_moves else a["duration_s"]
        a_from = max(0.0, a_cut - CONTEXT_S)
        joint = a["duration_s"] - a_from
        start = a_cut - a_from
    end = length = joint
    if b:
        b_cut = min(brk["b_cut_s"], b["duration_s"]) if head_moves else 0.0
        b_to = min(b["duration_s"], b_cut + CONTEXT_S)
        end = joint + b_cut
        length = joint + b_to
    plan = {"a_from": a_from, "b_to": b_to, "start": start, "joint": joint, "end": end, "length": length}
    return {k: None if v is None else round(v, 3) for k, v in plan.items()}


def changed_since_scan(brk, live):
    """Why a break's cut points can no longer be trusted, or None when they still can."""
    for track in (brk["a"], brk["b"]):
        if not track:
            continue
        now = live.get(track["id"])
        if not now or not now.get("mp3_url"):
            return f"{track['title']} is gone"
        if abs(now["duration"] / 1000 - track["duration_s"]) > DURATION_TOLERANCE_S:
            return f"{track['title']} was {track['duration_s']:.1f}s, now {now['duration'] / 1000:.1f}s"
    return None


def clip_curves(brk, plan, frames_dir):
    """Music and speech scores (0-100) and loudness (dB) along the clip; None where unmeasured."""
    count = round(plan["length"] / CURVE_HOP_S)
    curves = {name: [None] * count for name in ("music", "speech", "rms_db")}
    shifts = ((brk["a"], "trailing", -(plan["a_from"] or 0.0)), (brk["b"], "leading", plan["joint"]))
    for track, edge, shift in shifts:
        path = Path(frames_dir) / f"{track['id']}_{edge}.npz" if track else None
        if not path or not path.exists():
            continue
        with np.load(path) as data:
            centers = (data["offset_s"] + (np.arange(len(data["music"])) + 1) * data["hop_s"]) + shift
            on_a = edge == "trailing"
            keep = (centers >= 0) & (centers < plan["joint"] if on_a else centers >= plan["joint"])
            first, last = (0, plan["joint"]) if on_a else (plan["joint"], plan["length"])
            first, last = round(first / CURVE_HOP_S), min(count, round(last / CURVE_HOP_S))
            if not keep.any():
                continue
            measured = centers[keep]
            wanted = (np.arange(first, last) + 0.5) * CURVE_HOP_S
            nearest = np.abs(wanted[:, None] - measured[None, :]).argmin(axis=1)
            near = np.abs(wanted - measured[nearest]) <= 2 * CURVE_HOP_S
            for name, scale in (("music", 100), ("speech", 100), ("rms_db", 1)):
                values = data[name][keep]
                for slot, source, ok in zip(range(first, last), nearest, near, strict=True):
                    if ok:
                        curves[name][slot] = round(float(values[source]) * scale)
    return curves


def render_clip(brk, plan, sources, path):
    inputs, count = [], 0
    if brk["a"]:
        inputs += ["-ss", f"{plan['a_from']:.3f}", "-i", str(sources[brk["a"]["id"]])]
        count += 1
    if brk["b"]:
        inputs += ["-t", f"{plan['b_to']:.3f}", "-i", str(sources[brk["b"]["id"]])]
        count += 1
    mono = "".join(f"[{i}:a:0]aformat=sample_rates=48000:channel_layouts=mono[m{i}];" for i in range(count))
    joined = "".join(f"[m{i}]" for i in range(count))
    part = path.with_name(f"{path.stem}.part.ogg")
    subprocess.run(
        ["ffmpeg", "-nostdin", "-y", "-v", "error", *inputs, "-filter_complex",
         f"{mono}{joined}concat=n={count}:v=0:a=1[out]", "-map", "[out]", "-c:a", "libopus", "-b:a", "32k",
         str(part)],
        check=True)
    part.replace(path)


def page_side(track, cut_s):
    if not track:
        return None
    keys = ("id", "position", "title", "duration_s", "share_url")
    # The scan gives no cut on a Banter track: only the song beside it is cut.
    return {**{k: track[k] for k in keys}, "fixed": cut_s is None}


def build_show(date, breaks, frames_dir, clips_dir, storage_dirs):
    live = {t["id"]: t for t in bsa.fetch_show(date)["tracks"]}
    items, changed = [], []
    for brk in breaks:
        ident = item_id(brk)
        reason = changed_since_scan(brk, live)
        if reason:
            changed.append({"id": ident, "date": date, "reason": reason})
            continue
        plan = clip_plan(brk)
        clip = clips_dir / f"{ident}.ogg"
        if not clip.exists():
            sources = {}
            for track in filter(None, (brk["a"], brk["b"])):
                url = live[track["id"]]["mp3_url"]
                sources[track["id"]] = aea.local_blob_path(url, storage_dirs) or url
            render_clip(brk, plan, sources, clip)
        items.append({
            "id": ident, "section": section(brk), "date": date, "set": brk["set_name"],
            "a": page_side(brk["a"], brk["a_cut_s"]), "b": page_side(brk["b"], brk["b_cut_s"]),
            "transcript": brk["transcript"], **plan, "curves": clip_curves(brk, plan, frames_dir),
        })
    return items, changed


def render(data_dir, out_dir, storage_dirs, dates=None, workers=6):
    clips_dir = out_dir / "clips"
    clips_dir.mkdir(parents=True, exist_ok=True)
    shows = {}
    for report in sorted(data_dir.glob("*/report.json")):
        for brk in json.loads(report.read_text())["breaks"]:
            if section(brk) and (not dates or brk["date"] in dates):
                shows.setdefault((brk["date"], report.parent / "frames"), []).append(brk)

    items, changed, failed = [], [], []
    with ThreadPoolExecutor(workers) as pool:
        jobs = {date: pool.submit(build_show, date, breaks, frames, clips_dir, storage_dirs)
                for (date, frames), breaks in sorted(shows.items())}
        for n, (date, job) in enumerate(jobs.items(), 1):
            try:
                show_items, show_changed = job.result()
            except Exception as e:  # noqa: BLE001 - one bad show must not stop the rest
                failed.append({"date": date, "reason": f"{type(e).__name__}: {e}"})
                print(f"{date} FAILED: {e}", file=sys.stderr, flush=True)
                continue
            items += show_items
            changed += show_changed
            if n % 50 == 0 or n == len(jobs):
                print(f"{n}/{len(jobs)} shows, {len(items)} clips", file=sys.stderr, flush=True)
    (out_dir / "items.json").write_text(json.dumps({"items": items, "changed": changed, "failed": failed}))
    write_page(out_dir)
    print(f"{len(items)} breaks to review, {len(changed)} changed since the scan, {len(failed)} shows failed",
          file=sys.stderr)


def write_page(out_dir):
    data = json.loads((out_dir / "items.json").read_text())
    embedded = json.dumps(data, separators=(",", ":")).replace("<", "\\u003c")
    (out_dir / "review.html").write_text(TEMPLATE.read_text().replace("__DATA__", embedded))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = p.add_mutually_exclusive_group(required=True)
    mode.add_argument("--render", type=Path, metavar="SCAN_DIR", help="cut the clips and write the page")
    mode.add_argument("--page", type=Path, metavar="REVIEW_DIR", help="only rewrite review.html")
    p.add_argument("--out", type=Path, default=Path("data/banter_split/review"))
    p.add_argument("--show", action="append", metavar="YYYY-MM-DD", help="only these shows (repeatable)")
    p.add_argument("--storage-dir", type=Path, action="append", default=[],
                   help="extra Active Storage root to read audio from before the URL (repeatable)")
    p.add_argument("--workers", type=int, default=6)
    args = p.parse_args()
    if args.page:
        write_page(args.page)
        print(f"Page: {args.page / 'review.html'}", file=sys.stderr)
    else:
        render(args.render, args.out, args.storage_dir + aea.STORAGE_CANDIDATES, args.show, args.workers)


if __name__ == "__main__":
    main()
