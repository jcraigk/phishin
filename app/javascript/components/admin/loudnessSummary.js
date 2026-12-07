const signed = (value) => `${value > 0 ? "+" : ""}${value.toFixed(1)}`;

const fmt = (value) => (value == null ? "-" : value.toFixed(1));

export const loudnessSummary = (check) => {
  if (!check) return null;
  if (check.tracks_measured < check.tracks_total) {
    const missing = check.tracks_total - check.tracks_measured;
    return `${missing} of ${check.tracks_total} tracks could not be measured`;
  }
  if (!check.flagged) return null;
  const direction = check.deviation_lu > 0 ? "louder" : "quieter";
  return (
    `Plays ${Math.abs(check.deviation_lu).toFixed(1)} LU ${direction} than the library ` +
    `(${fmt(check.lufs)} vs ${fmt(check.reference_lufs)} LUFS, ` +
    `peak ${fmt(check.true_peak_db)} dBTP)`
  );
};

export const loudnessFixLabel = (check) => {
  const fix = check && check.fix;
  if (!fix) {
    if (!check || !check.flagged || check.tracks_measured < check.tracks_total) return null;
    return "No automatic fix: too little headroom for a lossless boost, and under the 4 LU limiter threshold";
  }
  if (fix.method === "limiter") return `Suggested: limiter boost ${signed(fix.gain_db)} dB (re-encodes)`;
  if (fix.gain_db < 0) return `Suggested: lossless cut ${signed(fix.gain_db)} dB`;
  const partial = fix.gain_db < -check.deviation_lu - 1.5 ? " (partial)" : "";
  return `Suggested: lossless boost ${signed(fix.gain_db)} dB${partial}`;
};
