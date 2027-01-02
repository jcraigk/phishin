import React, { useEffect, useState } from "react";
import { FontAwesomeIcon } from "@fortawesome/react-fontawesome";
import { faArrowDownLong, faArrowUpLong, faClockRotateLeft, faLocationCrosshairs, faPlay, faScissors, faTrashCan } from "@fortawesome/free-solid-svg-icons";
import SongPicker from "./SongPicker";
import { round1 } from "./stagingMath";

const DEFAULT_FADE_IN = 0.2;
const DEFAULT_FADE_OUT = 6.0;
const EDGE_CONTEXT_S = 2;
const MIN_TRACK_S = 1;

const StagedTrackRow = ({
  track, prev, next, startKind, endKind, selected, onSelect, onPlay, onPatch,
  onSplit, onCombine, onUncombine, onBoundary, onPlayFromSeam, onRemove, playhead, transport, busy,
  moveUpTo, moveDownTo, onChangeSet, setName, loading, totalS,
}) => {
  const [title, setTitle] = useState(track.title);
  const [boundary, setBoundary] = useState(track.end_s);
  const [fields, setFields] = useState({
    start_s: track.start_s,
    end_s: track.end_s,
    fade_in_s: track.fade_in_s,
    fade_out_s: track.fade_out_s,
  });

  useEffect(() => setTitle(track.title), [track.title]);
  useEffect(() => setBoundary(track.end_s), [track.end_s]);
  useEffect(() => {
    setFields({
      start_s: track.start_s,
      end_s: track.end_s,
      fade_in_s: track.fade_in_s,
      fade_out_s: track.fade_out_s,
    });
  }, [track.start_s, track.end_s, track.fade_in_s, track.fade_out_s]);

  const inside = playhead != null && playhead >= track.start_s && playhead <= track.end_s;

  const commitField = (key) => {
    if (fields[key] !== track[key]) onPatch(track, { [key]: fields[key] });
  };

  const numberField = (label, key, extra = {}, after = null) => {
    const input = (
      <input
        type="number"
        step="0.1"
        min="0"
        value={fields[key]}
        onChange={(e) => setFields((prev) => ({ ...prev, [key]: Number(e.target.value) }))}
        onBlur={() => commitField(key)}
        onKeyDown={(e) => { if (e.key === "Enter") commitField(key); }}
        {...extra}
      />
    );
    return (
      <label className="admin-audio-field">
        <span>{label}</span>
        {after ? <span className="admin-fade-controls">{input}{after}</span> : input}
      </label>
    );
  };

  const here = playhead == null ? null : round1(playhead);
  const startHereValid = here != null && (startKind === "seam"
    ? here >= prev.start_s + MIN_TRACK_S && here <= track.end_s - MIN_TRACK_S
    : here <= track.end_s - MIN_TRACK_S && (!prev || here >= prev.end_s));
  const endHereValid = here != null && here >= track.start_s + MIN_TRACK_S && (endKind === "seam"
    ? here <= next.end_s - MIN_TRACK_S
    : !next || here <= next.start_s);
  const startHere = () => (startKind === "seam" ? onBoundary(prev, here) : onPatch(track, { start_s: here }));
  const endHere = () => (endKind === "seam" ? onBoundary(track, here) : onPatch(track, { end_s: here }));

  const fadeLength = fields.fade_out_s > 0 ? fields.fade_out_s : DEFAULT_FADE_OUT;
  const fadeEnd = here == null ? null : Math.round((here + fadeLength) * 1000) / 1000;
  const fadeFits = fadeEnd != null && fadeEnd <= (next ? next.start_s : totalS);
  const fadeHereValid = fadeFits && here >= track.start_s + MIN_TRACK_S;
  const fadeHere = () => onPatch(track, { end_s: fadeEnd, fade_out_s: fadeLength });
  const fadeHereProblem = here != null && !fadeFits
    ? `Less than ${fadeLength}s of audio is left after the playhead`
    : null;

  const hereButton = (label, valid, action, problem = null) => (
    <button
      type="button"
      className="admin-trim-play"
      title={problem || (here == null ? label : `${label} (${here}s)`)}
      aria-label={label}
      disabled={busy || !valid}
      onClick={(e) => { e.preventDefault(); e.stopPropagation(); action(); }}
    >
      <FontAwesomeIcon icon={faLocationCrosshairs} />
    </button>
  );

  const fadeField = (label, key, defaultValue) => {
    const on = fields[key] > 0;
    const apply = (value) => {
      setFields((prev) => ({ ...prev, [key]: value }));
      onPatch(track, { [key]: value });
    };
    const audition = () => {
      const fade = on ? fields[key] : 0;
      if (key === "fade_in_s") onPlay(track, track.start_s);
      else onPlay(track, Math.max(track.start_s, track.end_s - fade - EDGE_CONTEXT_S));
    };
    return (
      <label className="admin-audio-field admin-fade-field">
        <span>
          <input
            type="checkbox"
            checked={on}
            disabled={busy}
            onChange={(e) => apply(e.target.checked ? defaultValue : 0)}
          />
          {label}
        </span>
        <span className="admin-fade-controls">
          <input
            type="number"
            step="0.1"
            min="0"
            value={on ? fields[key] : defaultValue}
            disabled={!on}
            onChange={(e) => setFields((prev) => ({ ...prev, [key]: Number(e.target.value) }))}
            onBlur={() => commitField(key)}
            onKeyDown={(e) => { if (e.key === "Enter") commitField(key); }}
          />
          {key === "fade_out_s" && hereButton("Start the fade out at the playhead", fadeHereValid, fadeHere, fadeHereProblem)}
          <button
            type="button"
            className="admin-trim-play"
            title={key === "fade_in_s" ? "Play the start with its fade" : "Play the end with its fade"}
            aria-label={key === "fade_in_s" ? "Play the start" : "Play the end"}
            disabled={busy || loading}
            onClick={(e) => { e.preventDefault(); e.stopPropagation(); audition(); }}
          >
            <FontAwesomeIcon icon={faPlay} />
          </button>
        </span>
      </label>
    );
  };

  return (
    <li className={`admin-staging-track${selected ? " is-selected" : ""}`} onClick={() => onSelect(track)}>
      <div className="admin-staging-track-header">
        <span className="admin-audio-position">{track.position}</span>
        <input
          className="admin-staging-title"
          type="text"
          value={title}
          disabled={busy}
          onChange={(e) => setTitle(e.target.value)}
          onBlur={() => { if (title.trim() !== "" && title !== track.title) onPatch(track, { title: title.trim() }); }}
        />
        {track.undo_combine && (
          <button
            type="button"
            title={`Undo the combine and restore ${track.undo_combine} as its own track`}
            aria-label={`Undo the combine and restore ${track.undo_combine}`}
            disabled={busy}
            onClick={(e) => { e.stopPropagation(); onUncombine(track); }}
          >
            <FontAwesomeIcon icon={faClockRotateLeft} />
          </button>
        )}
        {moveUpTo && (
          <button
            type="button"
            title={`Move up into ${setName(moveUpTo)}`}
            aria-label={`Move up into ${setName(moveUpTo)}`}
            disabled={busy}
            onClick={(e) => { e.stopPropagation(); onChangeSet(track, moveUpTo); }}
          >
            <FontAwesomeIcon icon={faArrowUpLong} />
          </button>
        )}
        {moveDownTo && (
          <button
            type="button"
            title={`Move down into ${setName(moveDownTo)}`}
            aria-label={`Move down into ${setName(moveDownTo)}`}
            disabled={busy}
            onClick={(e) => { e.stopPropagation(); onChangeSet(track, moveDownTo); }}
          >
            <FontAwesomeIcon icon={faArrowDownLong} />
          </button>
        )}
      </div>

      {selected && (
        <div className="admin-staging-track-body">
          {transport}

          <SongPicker
            value={track.songs}
            onChange={(list) => onPatch(track, { song_ids: list.map((s) => s.id) })}
          />

          <div className="admin-audio-fields">
            {numberField("Start", "start_s", {}, hereButton(startKind === "seam" ? "Move the seam to the playhead" : "Start at the playhead", startHereValid, startHere))}
            {startKind === "trim" && fadeField("Fade in", "fade_in_s", DEFAULT_FADE_IN)}
            {numberField("End", "end_s", {}, endKind === "trim" && hereButton("End at the playhead", endHereValid, endHere))}
            {endKind === "trim" && fadeField("Fade out", "fade_out_s", DEFAULT_FADE_OUT)}
          </div>

          {next && endKind === "seam" && (
            <div className="admin-staging-boundary">
              <span>Seam</span>
              <input
                type="number"
                step="0.1"
                className="admin-seam-input"
                value={boundary}
                disabled={busy}
                onChange={(e) => setBoundary(Number(e.target.value))}
                onBlur={() => { if (Math.abs(boundary - track.end_s) > 0.001) onBoundary(track, boundary); }}
              />
              {hereButton("Move the seam to the playhead", endHereValid, endHere)}
              <button
                type="button"
                disabled={busy || loading}
                title={`Play from the seam so you hear how ${next.title} begins`}
                onClick={() => onPlayFromSeam(track)}
              >
                <FontAwesomeIcon icon={faPlay} />
              </button>
            </div>
          )}

          {next && endKind === "trim" && (
            <div className="admin-staging-boundary is-gap">
              <span>Set break: {next.title} opens set {next.set}</span>
            </div>
          )}

          <div className="admin-audio-actions">
            <button
              type="button"
              title="Split this track in two at the playhead"
              aria-label="Split at playhead"
              disabled={busy || !inside}
              onClick={() => {
                if (window.confirm(`Split "${track.title}" at ${round1(playhead)}s?`)) onSplit(track, round1(playhead));
              }}
            >
              <FontAwesomeIcon icon={faScissors} />
            </button>
            {next && endKind === "seam" && (
              <button
                type="button"
                title={`Combine with ${next.title} into one track`}
                aria-label="Combine down"
                disabled={busy}
                onClick={() => {
                  if (window.confirm(`Combine "${track.title}" and "${next.title}" into one track?`)) onCombine(track);
                }}
              >
                <FontAwesomeIcon icon={faArrowDownLong} />
              </button>
            )}
            <button
              type="button"
              title="Remove this track from the show"
              aria-label="Remove track"
              disabled={busy}
              onClick={() => onRemove(track)}
            >
              <FontAwesomeIcon icon={faTrashCan} />
            </button>
          </div>
        </div>
      )}
    </li>
  );
};

export default StagedTrackRow;
