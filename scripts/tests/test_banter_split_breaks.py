import pytest


def track(bsa, tid, position, title="Song", set_name="Set 1", songs=None, slugs=None, tags=None):
    songs = songs if songs is not None else [title]
    return bsa.TrackInfo(
        id=tid, date="1997-11-22", set_name=set_name, position=position, title=title,
        slug=title.lower().replace(" ", "-"), duration_s=300.0, mp3_url=f"https://x/{tid}.mp3",
        song_titles=songs, song_slugs=slugs or [s.lower().replace(" ", "-") for s in songs],
        tags=tags or [])


def edge(bsa, tid, side, run_s, banter=None, music_run_s=None, near_miss=None):
    if side == "trailing":
        boundary = 300.0 - run_s
        region = [boundary, 300.0] if run_s else []
    else:
        boundary = run_s
        region = [0.0, run_s] if run_s else []
    return bsa.Edge(track_id=tid, edge=side, run_s=run_s, boundary_s=boundary, region=region,
                    character={}, banter=banter or [], near_miss=near_miss,
                    music_run_s=music_run_s)


def edges_for(bsa, spec):
    out = {}
    for tid, lead, tail in spec:
        out[(tid, "leading")] = edge(bsa, tid, "leading", lead)
        out[(tid, "trailing")] = edge(bsa, tid, "trailing", tail)
    return out


def joints(breaks):
    return [b for b in breaks if b.kind == "joint"]


def test_spanning_break_sums_sides(bsa):
    a, b = track(bsa, 1, 1, "Tweezer"), track(bsa, 2, 2, "Reba")
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges_for(bsa, [(1, 0, 6.0), (2, 5.0, 0)])))[0]
    assert brk.break_s == 11.0
    assert brk.placement == "spanning"


def test_sliver_side_is_ignored_for_placement(bsa):
    a, b = track(bsa, 1, 1, "Tweezer"), track(bsa, 2, 2, "Reba")
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges_for(bsa, [(1, 0, 12.0), (2, 0.6, 0)])))[0]
    assert brk.placement == "tail"
    assert brk.break_s == pytest.approx(12.6)


def test_banter_neighbor_counts_song_side_only(bsa):
    a, b = track(bsa, 1, 1, "Banter"), track(bsa, 2, 2, "Reba")
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges_for(bsa, [(1, 95.0, 95.0), (2, 4.0, 0)])))[0]
    assert brk.break_s == 4.0
    assert brk.neighbor == "banter"


def test_banter_neighbor_music_reported(bsa):
    a, b = track(bsa, 1, 1, "Banter"), track(bsa, 2, 2, "Reba")
    edges = edges_for(bsa, [(1, 95.0, 0.0), (2, 4.0, 0)])
    edges[(1, "trailing")] = edge(bsa, 1, "trailing", 0.0, music_run_s=6.0)
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges))[0]
    assert brk.neighbor_music_s == 6.0


def test_two_nonsong_tracks_make_no_candidate(bsa):
    a, b = track(bsa, 1, 1, "Banter"), track(bsa, 2, 2, "Intro")
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges_for(bsa, [(1, 95.0, 95.0), (2, 40.0, 40.0)])))[0]
    assert brk.placement == "none"
    assert brk.break_s == 0.0


def test_set_edges_emitted_for_first_and_last(bsa):
    tracks = [track(bsa, i, i, f"Song {i}") for i in (1, 2, 3)]
    breaks = bsa.build_breaks({"Set 1": tracks}, edges_for(bsa, [(1, 2, 2), (2, 2, 2), (3, 2, 2)]))
    assert len(joints(breaks)) == 2
    set_edges = [b for b in breaks if b.kind == "set_edge"]
    assert [(b.a and b.a.id, b.b and b.b.id) for b in set_edges] == [(None, 1), (3, None)]


def test_soundcheck_set_skipped(bsa):
    tracks = [track(bsa, i, i, f"Song {i}", set_name="Soundcheck") for i in (1, 2)]
    assert bsa.build_breaks({"Soundcheck": tracks}, edges_for(bsa, [(1, 20, 20), (2, 20, 20)])) == []


def test_narration_tag_buckets_head_as_narrated(bsa):
    a = track(bsa, 1, 1, "Tweezer")
    b = track(bsa, 2, 2, "Fee", tags=[{"name": "Narration", "starts_at_second": 2, "ends_at_second": None}])
    edges = edges_for(bsa, [(1, 0, 0), (2, 30.0, 0)])
    edges[(2, "leading")] = edge(bsa, 2, "leading", 30.0,
                                 banter=[{"start": 2.0, "end": 28.0, "text": "Once upon a time"}])
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges))[0]
    assert brk.narrated is True


def test_narrated_slug_without_tag(bsa):
    a = track(bsa, 1, 1, "Tweezer")
    b = track(bsa, 2, 2, "Harpua")
    edges = edges_for(bsa, [(1, 0, 0), (2, 30.0, 0)])
    edges[(2, "leading")] = edge(bsa, 2, "leading", 30.0,
                                 banter=[{"start": 2.0, "end": 28.0, "text": "Jimmy"}])
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges))[0]
    assert brk.narrated is True


def test_crowd_head_is_not_narrated(bsa):
    a = track(bsa, 1, 1, "Tweezer")
    b = track(bsa, 2, 2, "Harpua")
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges_for(bsa, [(1, 0, 0), (2, 30.0, 0)])))[0]
    assert brk.narrated is False


def test_character_speech_only(bsa):
    a, b = track(bsa, 1, 1, "Tweezer"), track(bsa, 2, 2, "Reba")
    edges = edges_for(bsa, [(1, 0, 20.0), (2, 0, 0)])
    edges[(1, "trailing")] = edge(bsa, 1, "trailing", 20.0, banter=[
        {"start": 281.0, "end": 289.0, "text": "Thank you"},
        {"start": 290.0, "end": 297.0, "text": "We'll be right back"}])
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges))[0]
    assert brk.character == "speech_only"
    assert brk.speech_s == pytest.approx(15.0)


def test_character_crowd_only_without_speech(bsa):
    a, b = track(bsa, 1, 1, "Tweezer"), track(bsa, 2, 2, "Reba")
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges_for(bsa, [(1, 0, 20.0), (2, 0, 0)])))[0]
    assert brk.character == "crowd_only"


def test_character_crowd_speech(bsa):
    a, b = track(bsa, 1, 1, "Tweezer"), track(bsa, 2, 2, "Reba")
    edges = edges_for(bsa, [(1, 0, 20.0), (2, 0, 0)])
    edges[(1, "trailing")] = edge(bsa, 1, "trailing", 20.0, banter=[
        {"start": 290.0, "end": 294.0, "text": "Thank you"}])
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges))[0]
    assert brk.character == "crowd_speech"


def test_banter_tags_inside_break_listed(bsa):
    a = track(bsa, 1, 1, "Tweezer", tags=[
        {"name": "Banter", "starts_at_second": 285, "notes": "Trey thanks the crowd"},
        {"name": "Banter", "starts_at_second": 100, "notes": "mid-song"}])
    b = track(bsa, 2, 2, "Reba")
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges_for(bsa, [(1, 0, 20.0), (2, 0, 0)])))[0]
    assert [t["notes"] for t in brk.banter_tags] == ["Trey thanks the crowd"]


def test_cut_points_recorded(bsa):
    a, b = track(bsa, 1, 1, "Tweezer"), track(bsa, 2, 2, "Reba")
    brk = joints(bsa.build_breaks({"Set 1": [a, b]}, edges_for(bsa, [(1, 0, 20.0), (2, 8.0, 0)])))[0]
    assert (brk.a_cut_s, brk.b_cut_s) == (280.0, 8.0)


@pytest.mark.parametrize("text", [
    "Thank you for watching!", "THANKS FOR WATCHING!", "BELL RINGING", "Thanks for watching.",
    "applause", "You",
])
def test_caption_hallucinations_dropped(bsa, text):
    assert bsa.drop_hallucinations([{"start": 0.0, "end": 2.0, "text": text}]) == []


@pytest.mark.parametrize("text", ["Thank you very much.", "Thank you so much for being here.", "OK"])
def test_real_speech_kept(bsa, text):
    assert len(bsa.drop_hallucinations([{"start": 0.0, "end": 2.0, "text": text}])) == 1
