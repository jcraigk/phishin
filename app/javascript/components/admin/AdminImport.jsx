import React, { useRef, useState } from "react";
import { useNavigate } from "react-router";
import { FontAwesomeIcon } from "@fortawesome/react-fontawesome";
import { faCloudArrowUp } from "@fortawesome/free-solid-svg-icons";
import { adminPost } from "./adminApi";
import IngestProgress from "./IngestProgress";
import { uploadFile, collectFiles, isStagingSource } from "./DirectUploader";

let nextFileId = 0;

const linkName = (url) => {
  if (url.includes("drive.google.com")) return "Google Drive link";
  const match = url.trim().match(/archive\.org\/(?:details|download)\/([^/?#]+)/);
  return match ? match[1] : url.trim();
};

const choiceSize = ({ files, bytes }) =>
  `${files} ${files === 1 ? "track" : "tracks"}, ${(bytes / 1e9).toFixed(1)} GB`;

const AdminImport = () => {
  const navigate = useNavigate();
  const [step, setStep] = useState("pick");
  const [date, setDate] = useState("");
  const [linkUrl, setLinkUrl] = useState("");
  const [choices, setChoices] = useState([]);
  const [showDate, setShowDate] = useState("");
  const [source, setSource] = useState("");
  const [files, setFiles] = useState([]);
  const [dragging, setDragging] = useState(false);
  const [jobId, setJobId] = useState(null);
  const [starting, setStarting] = useState(false);
  const [error, setError] = useState(null);
  const fileInputRef = useRef(null);

  const importFromLink = async ({ url = linkUrl.trim(), name = linkName(url), date: foundDate, whole } = {}) => {
    setError(null);
    setStarting(true);
    try {
      setSource(name);
      const res = await adminPost("/shows/link_import", {
        url,
        date: showDate || foundDate || undefined,
        whole,
      });
      if (res.choices) {
        setChoices(res.choices);
        return;
      }
      setChoices([]);
      setDate(res.date);
      setStep("ingesting");
      setJobId(res.job_id);
    } catch (e) {
      setError(e.message);
    } finally {
      setStarting(false);
    }
  };

  const importFromUpload = async () => {
    setError(null);
    setStarting(true);
    try {
      setSource("uploaded files");
      const res = await adminPost("/shows/upload_import", {
        signed_ids: uploaded.map((f) => f.signedId),
        date: showDate || undefined,
      });
      setDate(res.date);
      setStep("ingesting");
      setJobId(res.job_id);
    } catch (e) {
      setError(e.message);
    } finally {
      setStarting(false);
    }
  };

  const updateEntry = (id, changes) => {
    setFiles((prev) => prev.map((f) => (f.id === id ? { ...f, ...changes } : f)));
  };

  const upload = async (entry) => {
    updateEntry(entry.id, { progress: 0, failure: null });
    try {
      const signedId = await uploadFile(entry.file, (progress) => updateEntry(entry.id, { progress }));
      updateEntry(entry.id, { progress: 100, signedId });
    } catch (e) {
      updateEntry(entry.id, { failure: e.message });
    }
  };

  const removeFile = (id) => setFiles((prev) => prev.filter((f) => f.id !== id));

  const addFiles = (fileList) => {
    const additions = Array.from(fileList)
      .filter(isStagingSource)
      .map((f) => ({
        id: ++nextFileId,
        file: f,
        name: f.name,
        progress: 0,
        signedId: null,
        failure: null,
      }));
    if (additions.length === 0) return;
    setFiles((prev) => [...prev, ...additions]);

    additions.forEach(upload);
  };

  const uploaded = files.filter((f) => f.signedId);
  const canStage = files.length > 0 && uploaded.length === files.length && !starting;

  const fileLabel = (f) => {
    if (f.failure) return `failed: ${f.failure}`;
    if (f.signedId) return "uploaded";
    return `${f.progress}%`;
  };

  return (
    <div className="admin-import">
      {error && <p className="admin-error">{error}</p>}

      {step === "pick" && (
        <section className="admin-card">
          <header className="admin-card-header">
            <h2>Import Show</h2>
          </header>
          <div className="admin-card-body admin-import-step">
            <label htmlFor="admin-import-date">Show date (optional)</label>
            <input
              id="admin-import-date"
              type="date"
              value={showDate}
              onChange={(e) => setShowDate(e.target.value)}
            />

            <label htmlFor="admin-import-link">Archive.org or Google Drive link</label>
            <input
              id="admin-import-link"
              type="text"
              placeholder="https://..."
              value={linkUrl}
              onChange={(e) => {
                setLinkUrl(e.target.value);
                setChoices([]);
              }}
              onKeyDown={(e) => {
                if (e.key === "Enter" && linkUrl.trim() !== "" && !starting) {
                  importFromLink();
                }
              }}
            />
            <button
              type="button"
              onClick={() => importFromLink()}
              disabled={linkUrl.trim() === "" || starting}
            >
              <FontAwesomeIcon icon={faCloudArrowUp} /> Import
            </button>

            {choices.length > 0 && (
              <div className="admin-link-choices">
                <p>This link has {choices.length} folders of audio. Which one do you want?</p>
                <ul className="admin-file-list">
                  {choices.map((choice) => (
                    <li key={choice.url}>
                      <span className="admin-file-name">{choice.name}</span>
                      <span className="admin-file-status">
                        {choiceSize(choice)}
                        <button type="button" onClick={() => importFromLink(choice)} disabled={starting}>
                          Import
                        </button>
                      </span>
                    </li>
                  ))}
                </ul>
                <button type="button" onClick={() => importFromLink({ whole: true })} disabled={starting}>
                  Import them all as one show
                </button>
              </div>
            )}

            <p className="admin-import-or">or</p>

            <div
              className={`admin-dropzone${dragging ? " is-dragging" : ""}`}
              onDragOver={(e) => {
                e.preventDefault();
                setDragging(true);
              }}
              onDragLeave={() => setDragging(false)}
              onDrop={(e) => {
                e.preventDefault();
                setDragging(false);
                // The entries the collector reads are cleared once this handler
                // returns, so capture the transfer before the first await.
                const { dataTransfer } = e;
                collectFiles(dataTransfer, isStagingSource)
                  .then(addFiles)
                  .catch((err) => setError(err.message));
              }}
            >
              <p>Drop a zip, a show folder, or audio files (flac, shn, wav, mp3) and taper notes here, or</p>
              <input
                ref={fileInputRef}
                type="file"
                accept=".zip,.rar,.7z,.tar,.tgz,.flac,.shn,.wav,.aiff,.mp3,.txt,.ffp,.md5,.st5"
                multiple
                onChange={(e) => {
                  addFiles(e.target.files);
                  if (fileInputRef.current) fileInputRef.current.value = "";
                }}
              />
            </div>

            {files.length > 0 && (
              <ul className="admin-file-list">
                {files.map((f) => (
                  <li key={f.id}>
                    <span className="admin-file-name">{f.name}</span>
                    <span className={`admin-file-status${f.failure ? " is-failed" : ""}`}>
                      {fileLabel(f)}
                      {f.failure && (
                        <button type="button" onClick={() => upload(f)}>
                          Retry
                        </button>
                      )}
                      {(f.failure || f.signedId) && (
                        <button type="button" onClick={() => removeFile(f.id)}>
                          Remove
                        </button>
                      )}
                    </span>
                  </li>
                ))}
              </ul>
            )}

            <button type="button" onClick={importFromUpload} disabled={!canStage}>
              <FontAwesomeIcon icon={faCloudArrowUp} /> Import Show
            </button>
          </div>
        </section>
      )}

      {step === "ingesting" && (
        <IngestProgress
          jobId={jobId}
          title={source}
          onDone={() => navigate(`/admin/shows/${date}`)}
          onCancelled={() => {
            setJobId(null);
            setStep("pick");
          }}
          onError={(message) => {
            setError(message);
            setJobId(null);
            setStep("pick");
          }}
        />
      )}
    </div>
  );
};

export default AdminImport;
