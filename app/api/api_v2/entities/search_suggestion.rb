class ApiV2::Entities::SearchSuggestion < ApiV2::Entities::Base
  expose \
    :type,
    documentation: {
      type: "String",
      desc: "Type of the suggestion: 'show', 'song', 'venue', 'tag', or 'playlist'"
    }

  expose \
    :title,
    documentation: {
      type: "String",
      desc: "Name of the suggested item, or the date (YYYY-MM-DD) of a show"
    }

  expose \
    :detail,
    documentation: {
      type: "String",
      desc: "Secondary text such as a venue location or song alias, if any"
    }

  expose \
    :path,
    documentation: {
      type: "String",
      desc: "Path of the suggested item's page on the website"
    }
end
