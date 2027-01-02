import React, { useContext, useEffect, useState } from "react";
import { FontAwesomeIcon } from "@fortawesome/react-fontawesome";
import { faTrashCan } from "@fortawesome/free-solid-svg-icons";
import { EditorContext } from "./AdminShowEditor";
import { adminDelete, adminPatch, adminPost } from "./adminApi";
import TimeInput from "./TimeInput";

const TrackTagRow = ({ track, trackTag, onSaved, onError }) => {
  const [notes, setNotes] = useState(trackTag.notes || "");
  const [transcript, setTranscript] = useState(trackTag.transcript || "");
  const [busy, setBusy] = useState(false);

  useEffect(() => setNotes(trackTag.notes || ""), [trackTag.notes]);
  useEffect(() => setTranscript(trackTag.transcript || ""), [trackTag.transcript]);

  const save = async (body) => {
    setBusy(true);
    onError(null);
    try {
      onSaved(await adminPatch(`/track_tags/${trackTag.id}`, body));
    } catch (e) {
      onError(e.message);
    } finally {
      setBusy(false);
    }
  };

  const saveNotes = () => {
    if (notes === (trackTag.notes || "")) return;
    save({ notes });
  };

  const saveTranscript = () => {
    if (transcript === (trackTag.transcript || "")) return;
    save({ transcript });
  };

  const saveSecond = (field, seconds) => save({ [field]: seconds });

  const remove = async () => {
    if (!window.confirm(`Remove the ${trackTag.tag_name} tag from ${track.title}?`)) return;
    setBusy(true);
    onError(null);
    try {
      onSaved(await adminDelete(`/track_tags/${trackTag.id}`));
    } catch (e) {
      onError(e.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <li className="admin-tag-row">
      <div className="admin-tag-row-header">
        <span className="admin-tag-name">{trackTag.tag_name}</span>
        <input
          type="text"
          className="admin-tag-notes"
          placeholder="Notes"
          value={notes}
          disabled={busy}
          onChange={(e) => setNotes(e.target.value)}
          onBlur={saveNotes}
        />
        <TimeInput
          value={trackTag.starts_at_second}
          placeholder="Start"
          disabled={busy}
          onCommit={(seconds) => saveSecond("starts_at_second", seconds)}
        />
        <TimeInput
          value={trackTag.ends_at_second}
          placeholder="End"
          disabled={busy}
          onCommit={(seconds) => saveSecond("ends_at_second", seconds)}
        />
        <button
          type="button"
          className="admin-trash-button"
          aria-label={`Remove ${trackTag.tag_name} tag`}
          title="Remove tag"
          disabled={busy}
          onClick={remove}
        >
          <FontAwesomeIcon icon={faTrashCan} />
        </button>
      </div>
      <textarea
        className="admin-tag-transcript"
        rows={2}
        placeholder="Transcript"
        value={transcript}
        disabled={busy}
        onChange={(e) => setTranscript(e.target.value)}
        onBlur={saveTranscript}
      />
    </li>
  );
};

const AddTrackTag = ({ track, tags, onSaved, onError }) => {
  const [tagId, setTagId] = useState("");
  const [notes, setNotes] = useState("");
  const [transcript, setTranscript] = useState("");
  const [startsAt, setStartsAt] = useState(null);
  const [endsAt, setEndsAt] = useState(null);
  const [busy, setBusy] = useState(false);

  const takesTranscript = tags.find((tag) => tag.id === Number(tagId))?.name === "Banter";

  const add = async () => {
    if (tagId === "") return;
    setBusy(true);
    onError(null);
    try {
      onSaved(
        await adminPost(`/tracks/${track.id}/track_tags`, {
          tag_id: Number(tagId),
          notes,
          starts_at_second: startsAt,
          ends_at_second: endsAt,
          ...(takesTranscript && { transcript }),
        })
      );
      setTagId("");
      setNotes("");
      setTranscript("");
      setStartsAt(null);
      setEndsAt(null);
    } catch (e) {
      onError(e.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="admin-tag-add">
      <select
        aria-label="Tag"
        value={tagId}
        disabled={busy}
        onChange={(e) => setTagId(e.target.value)}
      >
        <option value="">Add a tag...</option>
        {tags.map((tag) => (
          <option key={tag.id} value={tag.id}>
            {tag.name}
          </option>
        ))}
      </select>
      <input
        type="text"
        className="admin-tag-notes"
        placeholder="Notes"
        value={notes}
        disabled={busy}
        onChange={(e) => setNotes(e.target.value)}
      />
      <TimeInput
        value={startsAt}
        placeholder="Start"
        disabled={busy}
        onCommit={setStartsAt}
      />
      <TimeInput
        value={endsAt}
        placeholder="End"
        disabled={busy}
        onCommit={setEndsAt}
      />
      {takesTranscript && (
        <textarea
          className="admin-tag-transcript"
          rows={2}
          placeholder="Transcript"
          value={transcript}
          disabled={busy}
          onChange={(e) => setTranscript(e.target.value)}
        />
      )}
      <button type="button" disabled={busy || tagId === ""} onClick={add}>
        Add
      </button>
    </div>
  );
};

const TagEditor = ({ track, tags }) => {
  const { setTrack } = useContext(EditorContext);
  const [error, setError] = useState(null);

  return (
    <div className="admin-tag-editor">
      {track.track_tags.length === 0 ? (
        <p className="admin-audio-status">No tags on this track.</p>
      ) : (
        <ul className="admin-tag-rows">
          {track.track_tags.map((trackTag) => (
            <TrackTagRow
              key={trackTag.id}
              track={track}
              trackTag={trackTag}
              onSaved={setTrack}
              onError={setError}
            />
          ))}
        </ul>
      )}
      <AddTrackTag track={track} tags={tags} onSaved={setTrack} onError={setError} />
      {error && <p className="admin-error">{error}</p>}
    </div>
  );
};

export default TagEditor;
