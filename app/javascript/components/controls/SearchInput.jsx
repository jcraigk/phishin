import React, { useState, useEffect, useId } from "react";
import { Link, useNavigate } from "react-router";
import HighlightedText from "./HighlightedText";
import { formatDate } from "../helpers/utils";
import { useSearchSuggestions } from "../hooks/useSearchSuggestions";

const MIN_SEARCH_LENGTH = 3;
const NO_SELECTION = -1;

const TYPE_LABELS = {
  show: "Shows",
  song: "Songs",
  venue: "Venues",
  tag: "Tags",
  playlist: "Playlists",
};

const SearchInput = ({ value, onChange, onSearch, onSelect, scope = "all", className = "", ...inputProps }) => {
  const [isOpen, setIsOpen] = useState(false);
  const [selectedIndex, setSelectedIndex] = useState(NO_SELECTION);
  const suggestions = useSearchSuggestions(value, scope, isOpen);
  const navigate = useNavigate();
  const listId = useId();

  const term = value.trim();
  const canSearch = term.length >= MIN_SEARCH_LENGTH;
  const optionCount = suggestions.length + (canSearch ? 1 : 0);
  const isListVisible = isOpen && suggestions.length > 0;
  const optionId = (index) => `${listId}-option-${index}`;

  useEffect(() => {
    setSelectedIndex(NO_SELECTION);
  }, [suggestions]);

  const close = () => {
    setIsOpen(false);
    setSelectedIndex(NO_SELECTION);
  };

  const handleChange = (e) => {
    onChange(e.target.value);
    setIsOpen(true);
    setSelectedIndex(NO_SELECTION);
  };

  const handleSearch = () => {
    close();
    onSearch();
  };

  const handleSelect = () => {
    close();
    onSelect?.();
  };

  const moveSelection = (step) => {
    if (!isListVisible) {
      setIsOpen(true);
      return;
    }
    const positions = optionCount + 1;
    setSelectedIndex((index) => ((index + 1 + step + positions) % positions) - 1);
  };

  const handleEnter = () => {
    const suggestion = isListVisible ? suggestions[selectedIndex] : null;
    if (!suggestion) {
      handleSearch();
      return;
    }
    navigate(suggestion.path);
    handleSelect();
  };

  const handleKeyDown = (e) => {
    if (e.nativeEvent.isComposing) return;
    const actions = {
      ArrowDown: () => moveSelection(1),
      ArrowUp: () => moveSelection(-1),
      Enter: handleEnter,
      Escape: close,
    };
    if (!actions[e.key]) return;
    e.preventDefault();
    actions[e.key]();
  };

  const keepInputFocused = (e) => e.preventDefault();

  const optionProps = (index) => ({
    id: optionId(index),
    role: "option",
    "aria-selected": index === selectedIndex,
    className: `search-suggestion ${index === selectedIndex ? "is-selected" : ""}`,
    onMouseDown: keepInputFocused,
  });

  const renderSuggestion = (suggestion, index) => {
    const isFirstOfType = suggestion.type !== suggestions[index - 1]?.type;
    const title = suggestion.type === "show" ? formatDate(suggestion.title) : suggestion.title;
    return (
      <React.Fragment key={suggestion.path}>
        {isFirstOfType && (
          <div className="search-suggestion-type" role="presentation">{TYPE_LABELS[suggestion.type]}</div>
        )}
        <Link to={suggestion.path} tabIndex={-1} onClick={handleSelect} {...optionProps(index)}>
          <span className="search-suggestion-title">
            <HighlightedText text={title} highlight={term} />
          </span>
          {suggestion.detail && <span className="search-suggestion-detail">{suggestion.detail}</span>}
        </Link>
      </React.Fragment>
    );
  };

  return (
    <div className="search-input">
      <input
        {...inputProps}
        className={`input ${className}`}
        type="text"
        value={value}
        onChange={handleChange}
        onKeyDown={handleKeyDown}
        onBlur={close}
        autoCapitalize="off"
        autoComplete="off"
        role="combobox"
        aria-autocomplete="list"
        aria-expanded={isListVisible}
        aria-controls={listId}
        aria-activedescendant={isListVisible && selectedIndex !== NO_SELECTION ? optionId(selectedIndex) : undefined}
      />
      {isListVisible && (
        <div id={listId} className="search-suggestions" role="listbox" aria-label="Search suggestions" onMouseDown={keepInputFocused}>
          {suggestions.map(renderSuggestion)}
          {canSearch && (
            <div onClick={handleSearch} {...optionProps(suggestions.length)}>
              <span className="search-suggestion-title">Search for "{term}"</span>
            </div>
          )}
        </div>
      )}
    </div>
  );
};

export default SearchInput;
