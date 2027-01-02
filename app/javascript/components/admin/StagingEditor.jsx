import React, { useContext, useEffect, useMemo, useRef, useState } from "react";
import { useNavigate } from "react-router";
import { FontAwesomeIcon } from "@fortawesome/react-fontawesome";
import { faArrowRotateLeft, faCheck, faClockRotateLeft, faPause, faPlay, faSpinner, faTrashCan } from "@fortawesome/free-solid-svg-icons";
import { EditorContext } from "./AdminShowEditor";
import WaveformScrubber from "./WaveformScrubber";
import StagedTrackRow from "./StagedTrackRow";
import useJobRunner from "./useJobRunner";
import { StagingPlayer } from "./StagingPlayer";
import { adminGet, adminPatch, adminPost, adminPut, adminDelete } from "./adminApi";
import { playbackHost, round1, viewWindow } from "./stagingMath";
import { setName, groupBySet, withPendingSets, addableSets as computeAddableSets } from "./sets";
import AddSetMenu from "./AddSetMenu";
import IssueList from "./IssueList";
import Spinner from "./Spinner";
import { authFetch, formatDate, formatDurationShow } from "../helpers/utils";

const EDGE_PAD_S = 30;
const MIN_TRACK_S = 1;
const SEAM_COLOR = "#d8b24a";

const StagingEditor = () => {
  const { show, setShow, reload } = useContext(EditorContext);
  const navigate = useNavigate();
  const staging = show.staging;
  const [selectedId, setSelectedId] = useState(staging.tracks[0]?.id ?? null);
  const [playhead, setPlayhead] = useState(null);
  const [playing, setPlaying] = useState(false);
  const [loading, setLoading] = useState(false);
  const [dragEdges, setDragEdges] = useState(null);
  const [peakData, setPeakData] = useState(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    if (!staging.peaks_url) {
      setPeakData(null);
      return undefined;
    }
    let cancelled = false;
    authFetch(staging.peaks_url)
      .then((res) => (res.ok ? res.arrayBuffer() : Promise.reject(new Error(`Waveform fetch failed (${res.status})`))))
      .then((buffer) => {
        if (!cancelled) setPeakData(new Uint8Array(buffer));
      })
      .catch((e) => {
        if (!cancelled) setError(e.message);
      });
    return () => {
      cancelled = true;
    };
  }, [staging.peaks_url]);
  const [error, setError] = useState(null);
  const playerRef = useRef(null);
  const { run, resume, busy: jobBusy, status, progress, error: jobError } = useJobRunner();

  // Every mutation response (a title edit, a boundary nudge) brings new track
  // objects and a freshly signed preview_url, even when the source files have
  // not changed. The player must survive those: it reads both through refs
  // rather than closed-over values, and the effect below is keyed on the
  // sources' identity (their ids), so a PATCH response does not tear down the
  // player, reload the preview and close its AudioContext out from under an
  // in-progress audition. Reading tracks live also means a seam moved during
  // playback takes effect at the new position.
  const previewUrlRef = useRef(staging.preview_url);
  previewUrlRef.current = staging.preview_url;
  const tracksRef = useRef(staging.tracks);
  tracksRef.current = staging.tracks;
  const sourceKey = staging.sources.map((s) => s.id).join(",");

  useEffect(() => {
    const player = new StagingPlayer({
      getPreviewUrl: () => previewUrlRef.current,
      getTrack: (id) => tracksRef.current.find((t) => t.id === id),
      getTrackAt: (t) => tracksRef.current.find((tr) => t >= tr.start_s && t < tr.end_s),
      isGap: (t) => playbackHost(tracksRef.current, t).gap,
      getFollowing: (track) => {
        const list = tracksRef.current;
        const index = list.findIndex((t) => t.id === track.id);
        const following = index >= 0 ? list[index + 1] : null;
        if (!following) return null;
        const touching = Math.abs(track.end_s - following.start_s) < 0.0005;
        return { track: following, jumpTo: touching ? null : following.start_s };
      },
      onTime: setPlayhead,
      onStop: () => setPlaying(false),
      onLoading: setLoading,
      onError: (e) => setError(e.message),
    });
    playerRef.current = player;
    return () => player.dispose();
  }, [sourceKey]);

  const tracks = staging.tracks;
  const [pendingSets, setPendingSets] = useState([]);
  const groups = useMemo(() => withPendingSets(groupBySet(tracks), pendingSets), [tracks, pendingSets]);
  const addableSets = computeAddableSets(tracks, pendingSets);

  const selected = useMemo(() => tracks.find((t) => t.id === selectedId) || tracks[0] || null, [tracks, selectedId]);
  const selectedIndex = selected ? tracks.indexOf(selected) : -1;
  const nextOf = (index) => tracks[index + 1] || null;

  const isSeam = (a, b) => Boolean(a && b && a.set === b.set);
  const kindsAt = (index) => {
    const t = tracks[index];
    const prev = tracks[index - 1];
    const following = tracks[index + 1];
    return {
      startKind: isSeam(prev, t) ? "seam" : "trim",
      endKind: isSeam(t, following) ? "seam" : "trim",
    };
  };

  // A reply can be lost after the server has saved the change, so a failed edit
  // re-reads the show rather than leave the old rows on screen.
  const refreshAfter = async (failure) => {
    try {
      setShow(await adminGet(`/shows/${show.date}`));
      if (!failure.status) setError(`${failure.message}. The tracks below are what the server has now.`);
    } catch {
      setError(`${failure.message}. Reload the page before trying again.`);
    }
  };

  const apply = (setter) => async (request) => {
    setError(null);
    setBusy(true);
    try {
      const payload = await request();
      setShow((prev) => ({ ...prev, staging: payload }));
      if (setter) setter(payload);
    } catch (e) {
      setError(e.message);
      await refreshAfter(e);
    } finally {
      setBusy(false);
    }
  };

  const base = `/shows/${show.date}/staging`;
  const patch = (track, changes) => apply()(() => adminPatch(`${base}/tracks/${track.id}`, changes));
  const split = (track, at) => apply()(() => adminPost(`${base}/tracks/${track.id}/split`, { at_s: at }));
  const combine = (track) => apply()(() => adminPost(`${base}/tracks/${track.id}/combine`));
  const uncombine = (track) => apply()(() => adminPost(`${base}/tracks/${track.id}/uncombine`));
  const boundary = (track, at) => apply()(() => adminPut(`${base}/tracks/${track.id}/boundary`, { at_s: at }));
  const changeSet = (track, set) => {
    setPendingSets((prev) => prev.filter((s) => s !== set));
    return patch(track, { set });
  };

  const remove = (track) => {
    if (!window.confirm(`Remove "${track.title}" from the show? Its audio will not be exported.`)) return;
    const index = tracks.indexOf(track);
    apply((payload) => setSelectedId(payload.tracks[Math.min(index, payload.tracks.length - 1)]?.id ?? null))(
      () => adminDelete(`${base}/tracks/${track.id}`)
    );
  };

  const play = (track, fromS, toS, next) => {
    setSelectedId(track.id);
    const envelope = next ? seamEnvelope(track, next) : track;
    playerRef.current.play(envelope, fromS, toS);
    setPlaying(true);
  };

  const stop = () => playerRef.current.stop();

  const playFrom = (t) => {
    const host = playbackHost(tracks, t).track || selected;
    playerRef.current.play(host, t, t > host.end_s ? staging.total_s : undefined);
    setPlaying(true);
  };

  const playFromPlayhead = () => {
    if (!selected) return;
    playFrom(playhead ?? selected.start_s);
  };

  const playFromSeam = (track) => {
    const following = tracks[tracks.indexOf(track) + 1];
    if (!following) return;
    playerRef.current.play(following, following.start_s);
    setPlaying(true);
  };

  useEffect(() => {
    const onKeyDown = (e) => {
      if (e.code !== "Space" || !selected) return;
      const tag = e.target.tagName;
      if (["INPUT", "TEXTAREA", "SELECT", "BUTTON"].includes(tag) || e.target.isContentEditable) return;
      e.preventDefault();
      if (playing) {
        stop();
        return;
      }
      playFromPlayhead();
    };
    document.addEventListener("keydown", onKeyDown);
    return () => document.removeEventListener("keydown", onKeyDown);
  });

  const commitIssues = [
    ...(show.venue_id ? [] : ["Choose a venue"]),
    ...tracks.filter((t) => t.songs.length === 0).map((t) => `${t.title} has no song`),
  ];
  const [commitIssuesShown, setCommitIssuesShown] = useState(false);
  useEffect(() => {
    if (commitIssues.length === 0) setCommitIssuesShown(false);
  }, [commitIssues.length]);

  const commit = () => {
    if (commitIssues.length > 0) {
      setCommitIssuesShown(true);
      return;
    }
    if (!window.confirm(`Commit ${tracks.length} tracks for ${formatDate(show.date)}? Audio renders once from the lossless source.`)) return;
    stop();
    run(() => adminPost(`${base}/commit`), () => reload());
  };

  useEffect(() => {
    if (staging.commit_job_id && !jobBusy) {
      resume(staging.commit_job_id, () => reload());
    }
  }, [staging.commit_job_id]);

  const discard = async () => {
    if (!window.confirm(`Discard staging for ${formatDate(show.date)}? The staged audio is deleted.`)) return;
    stop();
    try {
      await adminDelete(base);
      navigate("/admin");
    } catch (e) {
      setError(e.message);
    }
  };

  const edges = dragEdges || (selected && { start_s: selected.start_s, end_s: selected.end_s });
  const windowFor = (track) => {
    if (!track) return { start: 0, end: staging.total_s };
    const list = tracksRef.current;
    return viewWindow(list, list.findIndex((t) => t.id === track.id), EDGE_PAD_S);
  };
  const [viewSpan, setViewSpan] = useState(() => windowFor(selected));
  useEffect(() => {
    const track = tracksRef.current.find((t) => t.id === selectedId) || tracksRef.current[0] || null;
    if (track && !playing) setPlayhead(track.start_s);
  }, [selectedId]);

  const setKey = tracks.map((t) => t.set).join(",");
  const reach = selected && windowFor(selected);
  const reachKey = reach ? `${reach.start}:${reach.end}` : "";
  useEffect(() => {
    setViewSpan(windowFor(tracksRef.current.find((t) => t.id === selectedId) || tracksRef.current[0] || null));
  }, [selectedId, setKey, reachKey]);
  const span = viewSpan;

  const originEdges = selected && {
    start_s: selected.original_start_s ?? selected.start_s,
    end_s: selected.original_end_s ?? selected.end_s,
  };
  const selectedKinds = selected ? kindsAt(selectedIndex) : null;

  const neighborRange = (() => {
    if (!edges) return null;
    const prev = tracks[selectedIndex - 1];
    const following = nextOf(selectedIndex);
    const guides = [];
    const cuts = [];
    const segments = tracks
      .filter((t) => t.id !== selected.id && t.end_s > span.start && t.start_s < span.end)
      .map((t) => ({
        name: `seg-${t.id}`,
        start: Math.max(t.start_s, span.start) - span.start,
        end: Math.min(t.end_s, span.end) - span.start,
        label: t.title,
        side: t.start_s < selected.start_s ? "before" : "after",
        boundary: t.start_s > span.start && t.id !== following?.id,
      }));
    if (prev && selectedKinds.startKind === "trim" && edges.start_s - prev.end_s > 0.0005) {
      cuts.push({ name: "before", start: prev.end_s - span.start, end: edges.start_s - span.start });
    }
    if (following && selectedKinds.endKind === "trim" && following.start_s - edges.end_s > 0.0005) {
      cuts.push({ name: "after", start: edges.end_s - span.start, end: following.start_s - span.start });
    }
    const shifts = [];
    if (originEdges) {
      ["start_s", "end_s"].forEach((key) => {
        const now = dragEdges ? dragEdges[key] : selected[key];
        const from = originEdges[key];
        if (Math.abs(now - from) < 0.05) return;
        const side = key === "start_s" ? "start" : "end";
        const kind = selectedKinds[`${side}Kind`] === "seam" ? "seam" : side;
        shifts.push({
          name: key,
          kind,
          start: Math.min(now, from) - span.start,
          end: Math.max(now, from) - span.start,
          settled: !dragEdges,
        });
        guides.push({ name: `origin-${key}`, kind, seconds: from - span.start, label: `${from.toFixed(1)}s`, origin: true });
      });
    }
    return {
      start: edges.start_s - span.start,
      end: edges.end_s - span.start,
      segments,
      guides,
      cuts,
      shifts,
    };
  })();

  const markers = edges
    ? [
        {
          name: "start",
          seconds: edges.start_s - span.start,
          seam: selectedKinds.startKind === "seam",
          label: selectedKinds.startKind === "seam" ? "seam" : "start",
          color: selectedKinds.startKind === "seam" ? SEAM_COLOR : "var(--blue)",
        },
        {
          name: "end",
          seconds: edges.end_s - span.start,
          seam: selectedKinds.endKind === "seam",
          label: selectedKinds.endKind === "seam" ? "seam" : "end",
          color: selectedKinds.endKind === "seam" ? SEAM_COLOR : "var(--alert-red)",
        },
      ]
    : [];

  const moveEdge = (name, seconds) => {
    if (!selected) return;
    const t = span.start + seconds;
    const prev = tracks[selectedIndex - 1];
    const following = nextOf(selectedIndex);
    const { startKind, endKind } = kindsAt(selectedIndex);
    setDragEdges((current) => {
      const base = current || { start_s: selected.start_s, end_s: selected.end_s };
      if (name === "start") {
        const low = startKind === "seam" ? prev.start_s + MIN_TRACK_S : prev ? prev.end_s : 0;
        return { ...base, start_s: Math.min(Math.max(round1(t), low), base.end_s - MIN_TRACK_S) };
      }
      const high = endKind === "seam" ? following.end_s - MIN_TRACK_S : following ? following.start_s : staging.total_s;
      return { ...base, end_s: Math.max(Math.min(round1(t), high), base.start_s + MIN_TRACK_S) };
    });
  };

  const commitEdge = (name) => {
    if (!dragEdges || !selected) return;
    const key = name === "start" ? "start_s" : "end_s";
    const value = dragEdges[key];
    if (Math.abs(value - selected[key]) <= 0.001) {
      setDragEdges(null);
      return;
    }
    const prev = tracks[selectedIndex - 1];
    const following = nextOf(selectedIndex);
    const { startKind, endKind } = kindsAt(selectedIndex);
    let request;
    if (name === "start" && startKind === "seam") {
      request = boundary(prev, value);
    } else if (name === "end" && endKind === "seam") {
      request = boundary(selected, value);
    } else {
      request = patch(selected, { [key]: value });
    }
    request.finally(() => setDragEdges(null));
  };

  const edgesDirty = originEdges && selected &&
    (Math.abs(selected.start_s - originEdges.start_s) > 0.001 || Math.abs(selected.end_s - originEdges.end_s) > 0.001);
  const resetEdges = async () => {
    if (!edgesDirty) return;
    const prev = tracks[selectedIndex - 1];
    const { startKind, endKind } = kindsAt(selectedIndex);
    if (Math.abs(selected.start_s - originEdges.start_s) > 0.001) {
      if (startKind === "seam") await boundary(prev, originEdges.start_s);
      else await patch(selected, { start_s: originEdges.start_s });
    }
    const current = tracksRef.current.find((t) => t.id === selected.id) || selected;
    if (Math.abs(current.end_s - originEdges.end_s) > 0.001) {
      if (endKind === "seam") await boundary(current, originEdges.end_s);
      else await patch(current, { end_s: originEdges.end_s });
    }
  };

  const transport = selected && (
    <div className="admin-staging-transport">
      <WaveformScrubber
        waveformUrl={null}
        duration={span.end - span.start}
        playheadSeconds={playhead == null ? null : playhead - span.start}
        markers={markers}
        range={edges && neighborRange}
        peaks={peakData && { data: peakData, rate: staging.peaks_rate, offset: span.start }}
        onMarkerChange={moveEdge}
        onMarkerCommit={commitEdge}
        onSeek={(s) => {
          const t = span.start + s;
          setPlayhead(t);
          if (playing) playFrom(t);
        }}
      />
      <div className="admin-audio-actions">
        <button
          type="button"
          className="admin-trim-play"
          title={loading ? "Loading audio" : playing ? "Pause" : "Play"}
          aria-label={loading ? "Loading audio" : playing ? "Pause" : "Play"}
          disabled={loading}
          onClick={(e) => {
            e.stopPropagation();
            if (playing) {
              stop();
              return;
            }
            playFromPlayhead();
          }}
        >
          <FontAwesomeIcon icon={loading ? faSpinner : playing ? faPause : faPlay} spin={loading} />
        </button>
        <button
          type="button"
          className="admin-trim-play"
          title="Restart"
          aria-label="Restart"
          onClick={(e) => {
            e.stopPropagation();
            play(selected);
          }}
        >
          <FontAwesomeIcon icon={faArrowRotateLeft} />
        </button>
        <button
          type="button"
          className="admin-trim-play"
          title="Reset start and end to where the ingest placed them"
          aria-label="Reset start and end"
          disabled={!edgesDirty || busy}
          onClick={(e) => {
            e.stopPropagation();
            resetEdges();
          }}
        >
          <FontAwesomeIcon icon={faClockRotateLeft} />
        </button>
        {playhead != null && (
          <span className="admin-audio-status">{playhead.toFixed(1)}s</span>
        )}
      </div>
    </div>
  );

  if (jobBusy) {
    return (
      <div className="admin-staging">
        <section className="admin-card admin-card-narrow">
          <header className="admin-card-header">
            <h2>Committing {formatDate(show.date)}</h2>
          </header>
          <div className="admin-card-body">
            <div className="admin-stage">
              <div className="admin-stage-progress">
                <div className="admin-stage-bar" role="progressbar" aria-valuenow={progress ?? 0} aria-valuemin={0} aria-valuemax={100}>
                  <div className="admin-stage-fill" style={{ width: `${progress ?? 0}%` }} />
                </div>
                <span className="admin-stage-pct">{Math.round(progress ?? 0)}%</span>
              </div>
              <div className="admin-stage-detail">
                <Spinner accent />
                <span>{status || "Starting..."}</span>
              </div>
            </div>
          </div>
        </section>
      </div>
    );
  }

  return (
    <div className="admin-staging">
      {(error || jobError) && <p className="admin-error">{error || jobError}</p>}

      {staging.missing_tracks?.length > 0 && (
        <IssueList issues={staging.missing_tracks} noun="track" label="missing from this import" />
      )}

      <div className="admin-tracks-toolbar">
        <AddSetMenu
          options={addableSets}
          disabled={busy || jobBusy}
          onAdd={(set) => setPendingSets((prev) => [...prev, set])}
        />
      </div>

      <ul className="admin-staging-tracks">
        {groups.map((group, groupIndex) => [
          <li key={`set-${group.set}`} className="admin-staging-set-header">
            <span>{setName(group.set)}</span>
            {group.pending && (
              <button
                type="button"
                className="admin-trash-button admin-set-dismiss"
                title="Remove this empty set"
                onClick={() => setPendingSets((prev) => prev.filter((s) => s !== group.set))}
              >
                <FontAwesomeIcon icon={faTrashCan} />
              </button>
            )}
            {group.tracks.length > 0 && (
              <span className="admin-set-duration">
                {formatDurationShow(group.tracks.reduce((sum, { track }) => sum + (track.end_s - track.start_s), 0) * 1000)}
              </span>
            )}
          </li>,
          ...group.tracks.map(({ track, index }, itemIndex) => (
          <StagedTrackRow
            key={track.id}
            track={track}
            prev={tracks[index - 1] || null}
            next={nextOf(index)}
            startKind={kindsAt(index).startKind}
            endKind={kindsAt(index).endKind}
            moveUpTo={itemIndex === 0 && groupIndex > 0 ? groups[groupIndex - 1].set : null}
            moveDownTo={itemIndex === group.tracks.length - 1 && groupIndex < groups.length - 1 ? groups[groupIndex + 1].set : null}
            onChangeSet={changeSet}
            setName={setName}
            onPlayFromSeam={playFromSeam}
            selected={selected?.id === track.id}
            onSelect={(t) => setSelectedId(t.id)}
            onPlay={play}
            onPatch={patch}
            onSplit={split}
            onCombine={combine}
            onUncombine={uncombine}
            onBoundary={boundary}
            onRemove={remove}
            playhead={selectedIndex === index ? playhead : null}
            transport={selectedIndex === index ? transport : null}
            busy={busy || jobBusy}
            loading={loading}
            totalS={staging.total_s}
          />
          )),
        ])}
      </ul>

      <div className="admin-staging-commit">
        <button
          type="button"
          disabled={busy || jobBusy || tracks.length === 0}
          title="Render the tracks and create the show"
          onClick={commit}
        >
          <FontAwesomeIcon icon={faCheck} /> Commit
        </button>
        <button type="button" className="admin-danger" disabled={busy || jobBusy} onClick={discard}>
          <FontAwesomeIcon icon={faTrashCan} /> Discard
        </button>
      </div>
      {commitIssuesShown && commitIssues.length > 0 && (
        <IssueList issues={commitIssues} label="blocking the commit" />
      )}
    </div>
  );
};

const seamEnvelope = (first, second) => ({
  start_s: first.start_s,
  end_s: second.end_s,
  fade_in_s: first.fade_in_s,
  fade_out_s: 0,
  seam: { at: first.end_s, out: first.fade_out_s, in: second.fade_in_s },
});

export default StagingEditor;
