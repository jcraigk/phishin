import json

import numpy as np
import pytest

TALK = "We'd like to play a song for the people working down here tonight."


def side(tid, title="Reba", duration_s=300.0):
    return {"id": tid, "position": tid, "title": title, "slug": title.lower(), "duration_s": duration_s,
            "share_url": f"https://phish.in/1997-11-22/{title.lower()}"}


def brk(tail_s=20.0, head_s=10.0, transcript=TALK, neighbor=None, narrated=False, **sides):
    a, b = sides.get("a", side(1, "Tweezer")), sides.get("b", side(2))
    a_song = a and not (neighbor and a["title"] == "Banter")
    b_song = b and not (neighbor and b["title"] == "Banter")
    return {
        "date": "1997-11-22", "set_name": "Set 1", "kind": "joint" if a and b else "set_edge",
        "a": a, "b": b, "tail_s": tail_s, "head_s": head_s, "break_s": tail_s + head_s,
        "placement": "spanning", "transcript": transcript, "neighbor": neighbor, "narrated": narrated,
        "a_cut_s": a["duration_s"] - tail_s if a_song else None, "b_cut_s": head_s if b_song else None,
    }


def test_sections(review):
    assert review.section(brk()) == "talk"
    assert review.section(brk(a=side(1, "Memories"))) == "suspect"
    assert review.section(brk(4.0, 0.0, "", neighbor="banter", b=side(2, "Banter"))) == "merge"


@pytest.mark.parametrize("skipped", [
    {"transcript": "Woo!"}, {"tail_s": 5.0, "head_s": 5.0}, {"narrated": True},
])
def test_not_up_for_review(review, skipped):
    assert review.section(brk(**skipped)) is None


def test_plan_spanning_break(review):
    plan = review.clip_plan(brk())
    assert (plan["a_from"], plan["b_to"]) == (265.0, 25.0)
    assert (plan["start"], plan["joint"], plan["end"], plan["length"]) == (15.0, 35.0, 45.0, 60.0)


def test_plan_sliver_side_is_left_alone(review):
    plan = review.clip_plan(brk(tail_s=20.0, head_s=0.6))
    assert plan["end"] == plan["joint"]


def test_plan_context_stops_at_track_ends(review):
    plan = review.clip_plan(brk(tail_s=295.0, head_s=295.0))
    assert (plan["a_from"], plan["b_to"]) == (0.0, 300.0)


def test_plan_keeps_cuts_inside_the_track(review):
    plan = review.clip_plan({**brk(tail_s=20.0, head_s=299.5), "a_cut_s": 300.4, "b_cut_s": 300.4})
    assert (plan["start"], plan["end"]) == (plan["joint"], plan["length"])


def test_break_with_nothing_to_move_is_left_out(review):
    banter = brk(0.0, 4.8, "", neighbor="banter", a=side(1, "Banter"))
    assert review.section(banter) == "merge"
    assert review.section({**banter, "b_cut_s": 0.0}) is None


def test_plan_set_opener(review):
    plan = review.clip_plan(brk(tail_s=0.0, head_s=20.0, a=None))
    assert (plan["start"], plan["joint"], plan["end"], plan["length"]) == (0.0, 0.0, 20.0, 35.0)


def test_plan_set_closer(review):
    plan = review.clip_plan(brk(tail_s=20.0, head_s=0.0, b=None))
    assert (plan["start"], plan["joint"], plan["end"], plan["length"]) == (15.0, 35.0, 35.0, 35.0)


def test_plan_beside_banter_moves_song_side_only(review):
    plan = review.clip_plan(brk(0.0, 6.0, "", neighbor="banter", a=side(1, "Banter")))
    assert (plan["start"], plan["joint"], plan["end"]) == (15.0, 15.0, 21.0)


def test_item_id_survives_a_rebuild(review):
    assert review.item_id(brk()) == "1_2"
    assert review.item_id(brk(a=None)) == "start_2"
    assert review.item_id(brk(b=None)) == "1_end"


def test_changed_tracks_are_reported(review):
    live = {1: {"duration": 300_000, "mp3_url": "u1"}, 2: {"duration": 298_000, "mp3_url": "u2"}}
    assert "Reba" in review.changed_since_scan(brk(), live)
    live[2]["duration"] = 300_000
    assert review.changed_since_scan(brk(), live) is None
    del live[1]
    assert "Tweezer" in review.changed_since_scan(brk(), live)


def save_npz(path, offset_s, music):
    music = np.array(music, dtype=np.float16)
    np.savez_compressed(path, offset_s=offset_s, hop_s=0.48, window_s=60.0, music=music,
                        speech=music * 0, rms_db=music * 0 - 20)


def test_curves_placed_in_clip_time(review, tmp_path):
    save_npz(tmp_path / "1_trailing.npz", 240.0, [1.0] * 124)
    save_npz(tmp_path / "2_leading.npz", 0.0, [0.0] * 124)
    plan = review.clip_plan(brk())
    curves = review.clip_curves(brk(), plan, tmp_path)
    hop = review.CURVE_HOP_S
    assert len(curves["music"]) == round(plan["length"] / hop)
    assert curves["music"][int(20 / hop)] == 100
    assert curves["music"][int(50 / hop)] == 0


def test_curves_missing_frames_leave_gaps(review, tmp_path):
    curves = review.clip_curves(brk(), review.clip_plan(brk()), tmp_path)
    assert set(curves["music"]) == {None}


def test_page_embeds_items_safely(review, tmp_path):
    item = {"id": "1_2", "transcript": "</script><b>hi"}
    (tmp_path / "items.json").write_text(json.dumps({"items": [item], "changed": []}))
    review.write_page(tmp_path)
    page = (tmp_path / "review.html").read_text()
    assert "</script><b>hi" not in page
    assert '"1_2"' in page
