import { useState, useEffect } from "react";
import { useAudioFilter } from "../contexts/AudioFilterContext";

const MIN_TERM_LENGTH = 2;
const DEBOUNCE_MS = 150;

export const useSearchSuggestions = (term, scope, enabled) => {
  const [suggestions, setSuggestions] = useState([]);
  const { getAudioStatusParam } = useAudioFilter();
  const audioStatus = getAudioStatusParam();
  const trimmedTerm = term.trim();

  useEffect(() => {
    if (!enabled || trimmedTerm.length < MIN_TERM_LENGTH) {
      setSuggestions([]);
      return;
    }

    const controller = new AbortController();
    const fetchSuggestions = async () => {
      const params = new URLSearchParams({ term: trimmedTerm, scope, audio_status: audioStatus });
      try {
        const response = await fetch(`/api/v2/search_suggestions?${params}`, { signal: controller.signal });
        if (!response.ok) throw new Error(`Suggestions request failed: ${response.status}`);
        const data = await response.json();
        if (!controller.signal.aborted) setSuggestions(data.suggestions);
      } catch (error) {
        if (controller.signal.aborted) return;
        console.error("Error fetching suggestions:", error);
        setSuggestions([]);
      }
    };
    const timer = setTimeout(fetchSuggestions, DEBOUNCE_MS);

    return () => {
      clearTimeout(timer);
      controller.abort();
    };
  }, [trimmedTerm, scope, audioStatus, enabled]);

  return suggestions;
};
