import React, { useState } from "react";

// Keeps the typed text separate from the numeric value so the field can be
// emptied while editing. Leaving it empty restores the last value.
const NumberInput = ({ value, disabled, onChange, onCommit, ...rest }) => {
  const [draft, setDraft] = useState(null);

  const edit = (text) => {
    setDraft(text);
    if (text !== "" && onChange) onChange(Number(text));
  };

  const finish = () => {
    if (draft === null) return;
    setDraft(null);
    if (draft !== "" && onCommit) onCommit(Number(draft));
  };

  return (
    <input
      type="number"
      step="0.1"
      {...rest}
      value={disabled ? value : draft ?? value}
      disabled={disabled}
      onChange={(e) => edit(e.target.value)}
      onBlur={finish}
      onKeyDown={(e) => {
        if (e.key === "Enter") finish();
      }}
    />
  );
};

export default NumberInput;
