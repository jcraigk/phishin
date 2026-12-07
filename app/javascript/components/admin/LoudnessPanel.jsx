import React, { useCallback, useContext, useEffect, useState } from "react";
import { FontAwesomeIcon } from "@fortawesome/react-fontawesome";
import { faCheck, faVolumeHigh, faXmark } from "@fortawesome/free-solid-svg-icons";
import Spinner from "./Spinner";
import Modal from "./Modal";
import { EditorContext } from "./AdminShowEditor";
import useJobRunner from "./useJobRunner";
import { adminGet, adminPost } from "./adminApi";
import { loudnessFixLabel, loudnessSummary } from "./loudnessSummary";

const CONFIRM_NOTE =
  "Adjusts every track in this show. Limiter fixes re-encode the audio and back up the originals. " +
  "On a published show the old audio URLs keep working for 48 hours.";

const LoudnessPanel = () => {
  const { show, reload, setError } = useContext(EditorContext);
  const [check, setCheck] = useState(null);
  const [modal, setModal] = useState(null);
  const runner = useJobRunner();

  const load = useCallback(
    async (isCurrent = () => true) => {
      try {
        const data = await adminGet(`/shows/${show.date}/loudness`);
        if (isCurrent()) setCheck(data);
      } catch {
        if (isCurrent()) setCheck(null);
      }
    },
    [show.date]
  );

  useEffect(() => {
    let cancelled = false;
    load(() => !cancelled);
    return () => {
      cancelled = true;
    };
  }, [load, show]);

  useEffect(() => {
    if (runner.error) {
      setModal(null);
      setError(runner.error);
    }
  }, [runner.error, setError]);

  const summary = loudnessSummary(check);
  if (!summary && !runner.busy) return null;

  const fixLabel = loudnessFixLabel(check);
  const canFix = Boolean(check && check.fix);

  const runFix = () => {
    setModal("running");
    runner.run(
      () => adminPost(`/shows/${show.date}/loudness_fix`),
      async () => {
        setModal(null);
        await reload();
        await load();
      }
    );
  };

  return (
    <section className="admin-loudness-panel">
      <FontAwesomeIcon icon={faVolumeHigh} />
      <div className="admin-loudness-text">
        <span className="admin-attention">{summary}</span>
        {fixLabel && <span className="admin-loudness-fix">{fixLabel}</span>}
      </div>
      {canFix && (
        <button type="button" disabled={runner.busy} onClick={() => setModal("confirm")}>
          Fix loudness
        </button>
      )}

      {modal === "confirm" && (
        <Modal title="Fix loudness?" onClose={() => setModal(null)}>
          <p>{fixLabel}</p>
          <p className="admin-publish-note">{CONFIRM_NOTE}</p>
          <div className="admin-modal-actions">
            <button type="button" className="admin-publish-go" autoFocus onClick={runFix}>
              <FontAwesomeIcon icon={faCheck} /> Fix loudness
            </button>
            <button type="button" onClick={() => setModal(null)}>
              <FontAwesomeIcon icon={faXmark} /> Cancel
            </button>
          </div>
        </Modal>
      )}

      {modal === "running" && (
        <Modal title="Fixing loudness">
          <div className="admin-stage-detail">
            <Spinner accent />
            <span>{runner.status || "Starting..."}</span>
          </div>
        </Modal>
      )}
    </section>
  );
};

export default LoudnessPanel;
