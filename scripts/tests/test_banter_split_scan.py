import json
from types import SimpleNamespace

import numpy as np
import pytest


class FakeYamnet:
    """Scores frames from a waveform of timestamps: music where music_at(t) is true."""

    music_idx = 0
    crowd_idx = (1,)
    speech_idx = (2,)

    def __init__(self, music_at):
        self.music_at = music_at
        self.class_names = ["Music", "Crowd", "Speech", "Guitar"]

    def scores(self, waveform):
        out = np.zeros((len(waveform), 4))
        for i, t in enumerate(waveform):
            out[i, 0] = 0.9 if self.music_at(t) else 0.05
            out[i, 1] = 0.5
        return out


def timestamp_decode(hop):
    def decode(path, start_s, dur_s):
        return np.arange(start_s, start_s + dur_s, hop)
    return decode


def args(**kw):
    base = {"window": 60.0, "music_threshold": 0.2, "ring_threshold": 0.1}
    base.update(kw)
    return SimpleNamespace(**base)


def test_window_grows_until_run_ends(bsa, aea):
    yamnet = FakeYamnet(lambda t: t < 500)
    edge, frames = bsa.measure_edge(yamnet, "x.mp3", 900.0, "trailing", args(),
                                    decode=timestamp_decode(aea.FRAME_HOP_S))
    assert edge.run_s == pytest.approx(400, abs=1)
    assert frames["window_s"] == 480.0


def test_window_capped_at_track_length(bsa, aea):
    yamnet = FakeYamnet(lambda t: False)
    _edge, frames = bsa.measure_edge(yamnet, "x.mp3", 100.0, "leading", args(),
                                    decode=timestamp_decode(aea.FRAME_HOP_S))
    assert frames["window_s"] == 100.0


def test_near_miss_detected(bsa, aea):
    hop = aea.FRAME_HOP_S
    music = np.array([0.9] * 100 + [0.05] * round(20 / hop) + [0.6] * round(8 / hop)
                     + [0.05] * round(6 / hop))
    run = aea.measure_run(music, np.full(len(music), 0.5), np.zeros(len(music)),
                          np.full(len(music), -20.0), "trailing", 0.0, len(music) * hop,
                          0.2, 0.1)
    near = bsa.near_miss(music, "trailing", run.run_frames, hop, threshold=0.2)
    assert near["extra_run_s"] == pytest.approx(20, abs=1)
    assert near["gap_s"] == pytest.approx(8, abs=1)


def test_no_near_miss_when_music_continues(bsa, aea):
    hop = aea.FRAME_HOP_S
    music = np.array([0.9] * 200 + [0.05] * 20)
    run = aea.measure_run(music, np.full(len(music), 0.5), np.zeros(len(music)),
                          np.full(len(music), -20.0), "trailing", 0.0, len(music) * hop,
                          0.2, 0.1)
    assert bsa.near_miss(music, "trailing", run.run_frames, hop, threshold=0.2) is None


def test_music_edge_run(bsa, aea):
    hop = aea.FRAME_HOP_S
    music = np.array([0.9] * 10 + [0.05] * 50)
    assert bsa.music_edge_run(music, "leading", hop, 0.2) == pytest.approx(10 * hop)
    assert bsa.music_edge_run(music, "trailing", hop, 0.2) == 0.0


def test_track_music_bounds(bsa):
    track = bsa.TrackInfo(id=7, date="1997-11-22", set_name="Set 1", position=1, title="Tweezer",
                          slug="tweezer", duration_s=300.0, mp3_url="u", song_titles=["Tweezer"])
    lead = bsa.Edge(7, "leading", 3.0, 3.0, [0.0, 3.0], {})
    tail = bsa.Edge(7, "trailing", 10.0, 290.0, [290.0, 300.0], {})
    record = bsa.track_music(track, lead, tail)
    assert record["music_s"] == pytest.approx(287.0)
    assert (record["lead_run_s"], record["tail_run_s"]) == (3.0, 10.0)


def test_frames_saved_float16(bsa, tmp_path):
    frames = {"offset_s": 240.0, "hop_s": 0.48, "window_s": 60.0,
              "music": np.array([0.1, 0.2]), "crowd": np.array([0.3, 0.4]),
              "speech": np.array([0.0, 0.0]), "rms_db": np.array([-20.0, -30.0]),
              "scores": np.full((2, 4), 0.5)}
    path = bsa.save_frames(tmp_path, 7, "trailing", frames)
    assert path.name == "7_trailing.npz"
    data = np.load(path)
    assert data["music"].dtype == np.float16
    assert data["scores"].dtype == np.float16


def test_frames_keep_every_class_score(bsa):
    yamnet = FakeYamnet(lambda t: True)
    _edge, frames = bsa.measure_edge(yamnet, "x.mp3", 100.0, "leading", args(),
                                     decode=timestamp_decode(0.48))
    assert frames["scores"].shape == (len(frames["music"]), 4)


def test_class_names_written_beside_frames(bsa, tmp_path):
    def scan(date, *rest, **kw):
        return {"breaks": [], "tracks": []}

    bsa.scan_year(1997, tmp_path, args(), scan_fn=scan, dates=["1997-11-22"],
                  models=(FakeYamnet(lambda t: True), None))
    names = json.loads((tmp_path / "1997" / "frames" / "class_names.json").read_text())
    assert names == ["Music", "Crowd", "Speech", "Guitar"]


def test_resume_skips_done_shows(bsa, tmp_path):
    year_dir = tmp_path / "1997"
    year_dir.mkdir()
    existing = {"shows_done": ["1997-11-22"], "breaks": [{"date": "1997-11-22"}], "tracks": []}
    (year_dir / "report.json").write_text(json.dumps(existing))
    called = []

    def scan(date, *rest, **kw):
        called.append(date)
        return {"breaks": [{"date": date}], "tracks": []}

    bsa.scan_year(1997, tmp_path, args(), scan_fn=scan, dates=["1997-11-22", "1997-11-23"],
                  models=(None, None))
    report = json.loads((year_dir / "report.json").read_text())
    assert called == ["1997-11-23"]
    assert report["shows_done"] == ["1997-11-22", "1997-11-23"]
    assert len(report["breaks"]) == 2


def test_failed_show_is_retried_later(bsa, tmp_path):
    def scan(date, *rest, **kw):
        raise RuntimeError("ffmpeg failed")

    bsa.scan_year(1997, tmp_path, args(), scan_fn=scan, dates=["1997-11-22"], models=(None, None))
    report = json.loads((tmp_path / "1997" / "report.json").read_text())
    assert report["shows_done"] == []
    assert "ffmpeg failed" in report["failed"]["1997-11-22"]
