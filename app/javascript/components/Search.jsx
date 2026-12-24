import React, { useState, useEffect } from "react";
import { useSearchParams } from "react-router";
import { authFetch } from "./helpers/utils";
import SearchResults from "./SearchResults";
import LayoutWrapper from "./layout/LayoutWrapper";
import Loader from "./controls/Loader";
import SearchInput from "./controls/SearchInput";
import { FontAwesomeIcon } from "@fortawesome/react-fontawesome";
import { faSearch } from "@fortawesome/free-solid-svg-icons";
import { useAudioFilter } from "./contexts/AudioFilterContext";

const Search = () => {
  const [searchParams, setSearchParams] = useSearchParams();
  const urlTerm = searchParams.get("term") || "";
  const urlScope = searchParams.get("scope") || "all";
  const [term, setTerm] = useState(urlTerm);
  const [scope, setScope] = useState(urlScope);
  const [isSearching, setIsSearching] = useState(false);
  const [results, setResults] = useState(null);
  const { getAudioStatusParam } = useAudioFilter();
  const audioStatus = getAudioStatusParam();

  useEffect(() => {
    setTerm(urlTerm);
    setScope(urlScope);
  }, [urlTerm, urlScope]);

  useEffect(() => {
    if (!urlTerm) {
      setResults(null);
      setIsSearching(false);
      return;
    }

    let isStale = false;
    const performSearch = async () => {
      setIsSearching(true);
      try {
        const params = new URLSearchParams({ scope: urlScope, audio_status: audioStatus, exclude_show_tracks: true });
        const response = await authFetch(`/api/v2/search/${encodeURIComponent(urlTerm)}?${params}`);
        const data = await response.json();
        if (!isStale) setResults(data);
      } catch (error) {
        if (!isStale) console.error("Search error:", error);
      } finally {
        if (!isStale) setIsSearching(false);
      }
    };
    performSearch();

    return () => {
      isStale = true;
    };
  }, [urlTerm, urlScope, audioStatus]);

  const handleSearch = () => {
    if (!term) return;
    setSearchParams({ term, scope });
  };

  const sidebarContent = (
    <div className="sidebar-content">

      <div className="display-phone-only">
        <p className="has-text-weight-bold is-size-4">Search Results</p>
      </div>

      <div className="hidden-phone">
        <label className="label">Search Term</label>
        <SearchInput
          className="search-term-form"
          value={term}
          onChange={setTerm}
          onSearch={handleSearch}
          scope={scope}
          placeholder="Enter search term"
        />

        <label className="label scope-label">Scope</label>
        <div className="select">
          <select id="search-scope" value={scope} onChange={(e) => setScope(e.target.value)}>
            <option value="all">All</option>
            <option value="playlists">Playlists</option>
            <option value="shows">Shows</option>
            <option value="songs">Songs</option>
            <option value="tags">Tags</option>
            <option value="tracks">Tracks</option>
            <option value="venues">Venues</option>
          </select>
        </div>

        <button className="button ml-3" onClick={handleSearch}>
          <FontAwesomeIcon icon={faSearch} className="mr-1" />
          Search
        </button>
      </div>
    </div>
  );

  return (
    <LayoutWrapper sidebarContent={sidebarContent}>
      {isSearching ? (
        <Loader />
      ) : (
        results && <SearchResults results={results} term={urlTerm} />
      )}
    </LayoutWrapper>
  );
};

export default Search;
