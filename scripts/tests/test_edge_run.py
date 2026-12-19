import numpy as np
import pytest


def arrays(music):
    music = np.array(music, dtype=float)
    n = len(music)
    return music, np.full(n, 0.5), np.full(n, 0.1), np.full(n, -20.0)


def run(aea, music, edge, offset_s=0.0, duration_s=None):
    m, crowd, speech, rms = arrays(music)
    if duration_s is None:
        duration_s = offset_s + len(m) * aea.FRAME_HOP_S + aea.FRAME_WIN_S
    return aea.measure_run(m, crowd, speech, rms, edge, offset_s, duration_s,
                           music_threshold=0.2, ring_threshold=0.1)


def test_trailing_run_length(aea):
    result = run(aea, [0.9] * 100 + [0.05] * 30, "trailing")
    assert len(result.run_frames) == 30
    assert result.run_s == pytest.approx(30 * aea.FRAME_HOP_S)


def test_leading_run_boundary(aea):
    result = run(aea, [0.05] * 25 + [0.9] * 100, "leading")
    assert result.boundary_s == pytest.approx(24 * aea.FRAME_HOP_S + aea.FRAME_WIN_S)


def test_short_blip_does_not_end_run(aea):
    result = run(aea, [0.9] * 100 + [0.05] * 10 + [0.9] * 3 + [0.05] * 10, "trailing")
    assert len(result.run_frames) == 23


def test_character_fractions_sum_to_one(aea):
    result = run(aea, [0.9] * 100 + [0.05] * 30, "trailing")
    assert sum(result.character.values()) == pytest.approx(1.0, abs=0.02)


def test_no_run_puts_boundary_at_edge(aea):
    result = run(aea, [0.9] * 50, "trailing", offset_s=100.0, duration_s=125.0)
    assert result.run_frames == []
    assert result.boundary_s == 125.0
