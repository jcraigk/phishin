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
"""Throwaway spike for #469: can tuning be told apart from music?

YAMNet scores guitar tuning and noodling as music, so the banter split scan
cannot see it. This picks breaks from shows whose taper notes mention tuning,
renders a listen clip for each (end of track A joined to the start of track B,
with a minute of music either side), saves the full 521-class YAMNet scores for
the clip, and writes a labelling page. A human marks the tuning spans by ear and
exports labels.json; --analyze then compares candidate signals against them.

Usage:
  uv run scripts/tuning_explore.py --out data/banter_split/tuning
  uv run scripts/tuning_explore.py --out data/banter_split/tuning --analyze labels.json
"""

import argparse
import html
import importlib.util
import json
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

import numpy as np

SCRIPTS_DIR = Path(__file__).resolve().parent

# Taper notes put a tuning file mid-set in these shows.
MID_SET_DATES = [
    "1988-06-15", "1988-06-21", "1989-06-23", "1990-01-26", "1990-05-24", "1991-11-08",
    "1991-11-16", "1993-07-15", "1995-12-15", "1996-07-23", "1997-06-25", "2000-06-16",
    "2011-12-28",
]
# Taper notes open the show with crowd and tuning.
OPENER_DATES = ["1994-06-19", "1996-07-10", "1997-12-02", "2009-06-18", "2017-07-21", "2024-08-15"]
CONTEXT_S = 60.0
JOINTS_PER_SHOW = 2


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


def break_score(b):
    extra = sum(n["extra_run_s"] + n["gap_s"] for n in (b["near_miss"] or {}).values())
    return b["break_s"] + extra


def pick(date, breaks, opener):
    joints = [b for b in breaks if b["kind"] == "joint" and not b["neighbor"]]
    chosen = sorted(joints, key=break_score, reverse=True)[:JOINTS_PER_SHOW]
    if opener:
        first = next((b for b in breaks if b["kind"] == "set_edge" and b["a"] is None), None)
        if first:
            chosen.insert(0, first)
    return chosen


def render_clip(b, mp3_urls, out_path):
    """Clip of A's tail and B's head; returns its layout in clip seconds."""
    parts, layout = [], {}
    if b["a"]:
        a_start = max(0.0, b["a"]["duration_s"] - (b["tail_s"] + CONTEXT_S))
        parts.append(["-ss", f"{a_start:.2f}", "-i", mp3_urls[b["a"]["id"]]])
        a_len = b["a"]["duration_s"] - a_start
        layout["a_cut"] = (b["a_cut_s"] - a_start) if b["a_cut_s"] is not None else None
        layout["joint"] = a_len
    else:
        a_len = 0.0
        layout["joint"] = 0.0
    if b["b"]:
        b_len = min(b["b"]["duration_s"], b["head_s"] + CONTEXT_S)
        parts.append(["-ss", "0", "-t", f"{b_len:.2f}", "-i", mp3_urls[b["b"]["id"]]])
        layout["b_cut"] = a_len + b["b_cut_s"] if b["b_cut_s"] is not None else None
    inputs = [x for p in parts for x in p]
    n = len(parts)
    filt = "".join(f"[{i}:a]" for i in range(n)) + f"concat=n={n}:v=0:a=1[out]"
    subprocess.run(["ffmpeg", "-y", "-v", "error", *inputs, "-filter_complex", filt,
                    "-map", "[out]", "-ac", "1", "-b:a", "128k", str(out_path)], check=True)
    layout["length"] = float(aea.probe_duration(out_path))
    return layout


def svg_plot(scores, class_names, layout, width=900, height=140):
    music = scores[:, class_names.index("Music")]
    crowd = scores[:, [class_names.index(n) for n in aea.CROWD_CLASSES]].max(axis=1)
    speech = scores[:, class_names.index("Speech")]
    instr = scores[:, [class_names.index(n) for n in bsa.FRAME_EXTRA_CLASSES
                       if n not in ("Silence", "Tuning fork")]].max(axis=1)
    length = layout["length"]

    def line(values, color):
        pts = " ".join(f"{i * aea.FRAME_HOP_S / length * width:.1f},{height - v * height:.1f}"
                       for i, v in enumerate(values))
        return f"<polyline fill=none stroke='{color}' stroke-width=1.2 points='{pts}'/>"

    marks = ""
    for key, color in (("a_cut", "#c00"), ("joint", "#000"), ("b_cut", "#c00")):
        if layout.get(key) is not None:
            x = layout[key] / length * width
            marks += f"<line x1={x:.1f} x2={x:.1f} y1=0 y2={height} stroke='{color}' stroke-dasharray=4/>"
    return (f"<svg width={width} height={height} style='background:#f7f7f7'>"
            f"{line(music, '#2f6fd0')}{line(crowd, '#e08a00')}{line(speech, '#2a9d3f')}"
            f"{line(instr, '#888')}{marks}</svg>")


PAGE_JS = """
const KEY = 'tuning-labels';
const saved = JSON.parse(localStorage.getItem(KEY) || '{}');
document.querySelectorAll('.clip').forEach(row => {
  const id = row.dataset.id, audio = row.querySelector('audio'), spans = row.querySelector('.spans');
  const none = row.querySelector('.none');
  if (saved[id]) { spans.value = saved[id].spans; none.checked = saved[id].none; }
  const store = () => { saved[id] = {spans: spans.value, none: none.checked};
                        localStorage.setItem(KEY, JSON.stringify(saved)); };
  spans.addEventListener('input', store); none.addEventListener('change', store);
  row.querySelector('.mark').addEventListener('click', () => {
    spans.value += (spans.value && !spans.value.endsWith('-') ? ', ' : '') +
      audio.currentTime.toFixed(1) + (spans.value.split(',').pop().includes('-') ||
      !spans.value ? '-' : '');
    store();
  });
  const svg = row.querySelector('svg');
  const length = parseFloat(row.dataset.length);
  const head = document.createElementNS('http://www.w3.org/2000/svg', 'line');
  head.setAttribute('y1', 0); head.setAttribute('y2', svg.getAttribute('height'));
  head.setAttribute('stroke', '#d6336c'); head.setAttribute('stroke-width', 2);
  head.style.display = 'none';
  svg.appendChild(head);
  const draw = () => {
    const x = audio.currentTime / length * parseFloat(svg.getAttribute('width'));
    head.setAttribute('x1', x); head.setAttribute('x2', x);
    head.style.display = audio.currentTime > 0 ? '' : 'none';
  };
  const tick = () => { draw(); if (!audio.paused) requestAnimationFrame(tick); };
  audio.addEventListener('play', () => {
    document.querySelectorAll('audio').forEach(other => { if (other !== audio) other.pause(); });
    tick();
  });
  audio.addEventListener('seeked', draw);
  audio.addEventListener('pause', draw);
  svg.addEventListener('click', e => {
    const r = e.currentTarget.getBoundingClientRect();
    audio.currentTime = (e.clientX - r.left) / r.width * length;
    audio.play();
  });
});
document.getElementById('export').addEventListener('click', () => {
  const out = {};
  for (const [id, v] of Object.entries(saved)) {
    out[id] = {none: v.none, spans: v.spans.split(',').map(s => s.trim()).filter(Boolean)
      .map(s => s.split('-').map(Number)).filter(p => p.length === 2 && p.every(n => !isNaN(n)))};
  }
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([JSON.stringify(out, null, 2)], {type: 'application/json'}));
  a.download = 'labels.json'; a.click();
});
"""


def write_page(out_dir, clips):
    rows = []
    for c in clips:
        rows.append(
            f"<div class=clip data-id='{c['id']}' data-length='{c['layout']['length']:.2f}'>"
            f"<h3>{html.escape(c['date'])} &middot; {html.escape(c['a_title'])} | "
            f"{html.escape(c['b_title'])} <small>(detected break {c['break_s']:.1f}s)</small></h3>"
            f"{c['svg']}<br><audio controls preload=none src='clips/{c['id']}.mp3'></audio> "
            f"<button class=mark>Mark start/end at playhead</button> "
            f"<input class=spans size=40 placeholder='tuning spans, e.g. 61.5-80, 95-101'> "
            f"<label><input type=checkbox class=none> no tuning</label></div>")
    page = (
        "<!doctype html><meta charset=utf-8><title>Tuning labels (#469)</title>"
        "<style>body{font-family:sans-serif;margin:2em;max-width:960px}"
        ".clip{border-bottom:1px solid #ddd;padding:1em 0}h3{font-size:15px;margin:.2em 0}"
        "svg{cursor:pointer;display:block;margin:.4em 0}</style>"
        "<h1>Mark the tuning</h1><p>Each clip is the end of one track joined to the start of the "
        "next. Lines: <b style=color:#2f6fd0>music</b>, <b style=color:#e08a00>crowd</b>, "
        "<b style=color:#2a9d3f>speech</b>, <b style=color:#888>strongest instrument</b>. Red "
        "dashes are where the scan thinks music ends and starts; black is the current track "
        "boundary. Click the plot to jump there. Mark each tuning span (any instrument checking, "
        "tuning or noodling that is not the song) in clip seconds, or tick no tuning. Progress "
        "saves in this browser.</p><button id=export>Export labels.json</button>"
        + "".join(rows) + f"<script>{PAGE_JS}</script>")
    (out_dir / "label.html").write_text(page)


def rebuild_page(out_dir):
    """Rewrite label.html from the saved clips, scores and class names; no audio work."""
    clips = json.loads((out_dir / "clips.json").read_text())
    class_names = json.loads((out_dir / "class_names.json").read_text())
    for c in clips:
        scores = np.load(out_dir / "scores" / f"{c['id']}.npz")["scores"].astype(np.float32)
        c["svg"] = svg_plot(scores, class_names, c["layout"])
    write_page(out_dir, clips)
    print(f"Rewrote {out_dir / 'label.html'}", file=sys.stderr)


def build(out_dir):
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "clips").mkdir(exist_ok=True)
    (out_dir / "scores").mkdir(exist_ok=True)
    yamnet = bsa.SplitYamnet()
    args = SimpleNamespace(window=60.0, music_threshold=0.2, ring_threshold=0.1, frames=False,
                           storage_dir=[])
    clips = []
    for date in MID_SET_DATES + OPENER_DATES:
        print(f"{date} scanning", file=sys.stderr, flush=True)
        show = bsa.fetch_show(date)
        urls = {t["id"]: t["mp3_url"] for t in show["tracks"] if t.get("mp3_url")}
        result = bsa.scan_show(date, yamnet, None, args, fetch=lambda _d, s=show: s)
        for b in pick(date, result["breaks"], date in OPENER_DATES):
            cid = f"{date}_{(b['a'] or {}).get('id', 'start')}_{(b['b'] or {}).get('id', 'end')}"
            clip_path = out_dir / "clips" / f"{cid}.mp3"
            layout = render_clip(b, urls, clip_path)
            scores = yamnet.scores(aea.decode_segment(clip_path, 0.0, layout["length"]))
            np.savez_compressed(out_dir / "scores" / f"{cid}.npz", scores=scores.astype(np.float16))
            clips.append({
                "id": cid, "date": date, "break_s": b["break_s"], "layout": layout,
                "a_title": (b["a"] or {}).get("title", "(set start)"),
                "b_title": (b["b"] or {}).get("title", "(set end)"),
                "svg": svg_plot(scores, yamnet.inner.class_names, layout),
            })
    (out_dir / "clips.json").write_text(json.dumps(
        [{k: v for k, v in c.items() if k != "svg"} for c in clips], indent=2))
    (out_dir / "class_names.json").write_text(json.dumps(yamnet.inner.class_names))
    write_page(out_dir, clips)
    print(f"{len(clips)} clips. Label page: {out_dir / 'label.html'}", file=sys.stderr)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--out", type=Path, default=Path("data/banter_split/tuning"))
    p.add_argument("--analyze", type=Path, metavar="LABELS_JSON")
    p.add_argument("--page", action="store_true", help="only rewrite label.html from saved data")
    args = p.parse_args()
    if args.page:
        rebuild_page(args.out)
        return
    if args.analyze:
        raise SystemExit("--analyze comes after labelling; not written yet")
    build(args.out)


if __name__ == "__main__":
    main()
