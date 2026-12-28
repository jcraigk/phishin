import json

import pytest


def brk(break_s, placement="spanning", neighbor=None, narrated=False, character="crowd_only",
        kind="joint", date="1997-11-22", near_miss=None, neighbor_music_s=None, transcript="",
        a_title="Tweezer", b_title="Reba", a_duration_s=600.0, tail_s=None):
    tail_s = break_s / 2 if tail_s is None else tail_s
    return {
        "date": date, "set_name": "Set 1", "kind": kind,
        "a": {"id": 1, "title": a_title, "position": 1, "duration_s": a_duration_s, "share_url": "https://phish.in/1997-11-22/tweezer"},
        "b": {"id": 2, "title": b_title, "position": 2, "duration_s": 600.0, "share_url": "https://phish.in/1997-11-22/reba"},
        "tail_s": tail_s, "head_s": break_s - tail_s, "break_s": break_s,
        "placement": placement, "character": character, "speech_s": 0.0, "transcript": transcript,
        "neighbor": neighbor, "narrated": narrated, "banter_tags": [], "near_miss": near_miss,
        "neighbor_music_s": neighbor_music_s, "a_cut_s": 280.0, "b_cut_s": 8.0,
    }


def test_qualifies_uses_whole_break(bsa):
    assert bsa.qualifies(brk(16.0), 15.0)
    assert not bsa.qualifies(brk(16.0), 20.0)


def test_placement_none_never_qualifies(bsa):
    assert not bsa.qualifies(brk(40.0, placement="none"), 15.0)


def test_banter_neighbor_ignores_threshold(bsa):
    assert bsa.qualifies(brk(3.5, placement="head", neighbor="banter"), 25.0)


def test_banter_neighbor_below_minimum(bsa):
    assert not bsa.qualifies(brk(2.5, placement="head", neighbor="banter"), 15.0)


def test_summary_counts_per_threshold(bsa):
    summary = bsa.summarize([brk(17.0), brk(22.0), brk(30.0)])
    assert {k: v["breaks"] for k, v in summary.items()} == {"15": 3, "20": 2, "25": 1}


def test_shows_counted_once(bsa):
    summary = bsa.summarize([brk(17.0), brk(18.0), brk(19.0, date="1997-11-23")])
    assert summary["15"]["shows"] == 2


def test_minutes_moved(bsa):
    assert bsa.summarize([brk(30.0), brk(30.0)])["15"]["minutes_moved"] == 1.0


def test_buckets(bsa):
    summary = bsa.summarize([
        brk(20.0), brk(20.0, kind="set_edge"), brk(5.0, placement="head", neighbor="banter"),
        brk(20.0, placement="head", neighbor="intro"), brk(20.0, narrated=True),
    ])
    assert summary["15"]["by_bucket"] == {
        "joint": 1, "set_edge": 1, "merge_banter": 1, "next_to_intro": 1, "narrated": 1}


def test_banter_edges_with_music_counted(bsa):
    summary = bsa.summarize([brk(0.0, placement="none", neighbor="banter", neighbor_music_s=6.0)])
    assert summary["15"]["banter_edges_with_music"] == 1


TALK = "We'd like to play a song for the people working down here tonight."


def test_narrated_not_in_speech_counts(bsa):
    summary = bsa.summarize([brk(20.0, narrated=True, transcript=TALK)])
    assert summary["15"]["by_bucket"]["narrated"] == 1
    assert summary["15"]["by_speech"] == {}


@pytest.mark.parametrize(("transcript", "expected"), [
    (TALK, "talk"),
    (f"Thank you so much for watching! {TALK}", "talk"),
    ("Thank you very much.", "few_words"),
    ("Let's go! Let's go! Let's go! Let's go! Let's go!", "few_words"),
    ("Thank you so much for watching this video and I'll see you in the next one.", "crowd_only"),
    ("Don't forget to like, share, and subscribe to our channel!", "crowd_only"),
    ("I'll see you in the next video.", "crowd_only"),
    ('["Pomp and Circumstance"]', "crowd_only"),
    ("Oh", "crowd_only"),
    ("Cheers and applause", "crowd_only"),
    ("", "crowd_only"),
])
def test_speech_level(bsa, transcript, expected):
    assert bsa.speech_level(transcript) == expected


def test_talk_about_a_video_is_kept(bsa):
    assert bsa.speech_level("We finally have consented to do our first video, folks, ready?") == "talk"


def test_run_covering_much_of_a_track_is_suspect(bsa):
    assert bsa.bucket(brk(130.0, tail_s=130.0, a_duration_s=300.0)) == "suspect"
    assert bsa.bucket(brk(110.0, tail_s=110.0, a_duration_s=300.0)) == "joint"


def test_a_cappella_side_is_suspect(bsa):
    assert bsa.bucket(brk(20.0, a_title="Amazing Grace")) == "suspect"
    assert bsa.bucket(brk(20.0, b_title="Lengthwise")) == "suspect"


def test_a_cappella_track_without_a_run_is_not_suspect(bsa):
    assert bsa.bucket(brk(20.0, tail_s=20.0, b_title="Amazing Grace")) == "joint"


def test_only_the_song_beside_the_break_counts_in_a_medley(bsa):
    assert bsa.bucket(brk(20.0, a_title="Reba > Amazing Grace")) == "suspect"
    assert bsa.bucket(brk(20.0, a_title="Amazing Grace > Reba")) == "joint"


def test_suspects_left_out_of_totals(bsa):
    summary = bsa.summarize([brk(30.0), brk(30.0, a_title="Memories", date="1997-11-23")])["15"]
    assert (summary["breaks"], summary["shows"], summary["minutes_moved"]) == (1, 1, 0.5)
    assert (summary["suspects"], summary["suspect_minutes"]) == (1, 0.5)
    assert summary["by_speech"] == {"crowd_only": 1}


def test_minutes_by_speech(bsa):
    summary = bsa.summarize([brk(30.0, transcript=TALK), brk(60.0)])["15"]
    assert summary["minutes_by_speech"] == {"talk": 0.5, "crowd_only": 1.0}


def test_near_miss_counts_breaks_that_would_qualify(bsa):
    near = {"trailing": {"gap_s": 6.0, "extra_run_s": 8.0}}
    summary = bsa.summarize([brk(10.0, near_miss=near), brk(4.0, near_miss=near)])
    assert summary["15"]["near_misses"] == 1


def test_samples_sorted_longest_first(bsa):
    summary = bsa.summarize([brk(17.0), brk(40.0), brk(22.0)])
    assert [s["break_s"] for s in summary["15"]["samples"]["joint"]] == [40.0, 22.0, 17.0]


def music_track(lead, tail, nonsong=None):
    return {"track_id": 1, "date": "1997-11-22", "position": 1, "title": "Tweezer",
            "duration_s": 600.0, "music_start_s": lead, "music_end_s": 600.0 - tail,
            "music_s": 600.0 - lead - tail, "lead_run_s": lead, "tail_run_s": tail,
            "nonsong": nonsong}


def test_summarize_music_below_threshold(bsa):
    music = bsa.summarize_music([music_track(4.0, 12.0), music_track(30.0, 0.0)])
    assert music["nonmusic_below_min"]["15"] == pytest.approx((4 + 12) / 60, abs=0.01)
    assert music["edge_histogram"]["[3,5)"] == 1


def test_summarize_music_skips_nonsong_tracks(bsa):
    music = bsa.summarize_music([music_track(4.0, 12.0), music_track(90.0, 90.0, nonsong="banter")])
    assert music["tracks"] == 1


def test_summarize_music_skips_suspect_tracks(bsa):
    quiet = {**music_track(5.0, 5.0), "title": "Sweet Adeline"}
    mostly_nonmusic = music_track(300.0, 0.0)
    music = bsa.summarize_music([music_track(4.0, 12.0), quiet, mostly_nonmusic])
    assert (music["tracks"], music["suspect_tracks"]) == (1, 2)


def test_write_report_files(bsa, tmp_path):
    summary = {"breaks": bsa.summarize([brk(17.0)]), "music": bsa.summarize_music([music_track(4.0, 12.0)])}
    bsa.write_report(tmp_path, summary)
    assert json.loads((tmp_path / "summary.json").read_text())["breaks"]["15"]["breaks"] == 1
    html = (tmp_path / "report.html").read_text()
    assert "https://phish.in/1997-11-22/tweezer" in html
