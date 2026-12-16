# frozen_string_literal: true

module Geomash
  class Parser
    # Preparation of the searched term shared by the three providers.
    module Terms
      STREET_ENDING = /(?:ave|avenue|street|st|road|rd)\.*,/

      module_function

      # The term as it is sent to a geocoder (may be nil or blank).
      def prepare(term, parse_term_flag)
        term = Standardizer.parse_for_geographic_term(term) if parse_term_flag
        Standardizer.standardize_geographic_term(term)
      end

      # A multi-part term that is neither a street address nor holds a number,
      # e.g. "Hyde Park, Boston, Mass." Mapquest and Bing answer those badly
      # (a neighborhood, just the state, or a place in another town), so Google
      # gets them.
      def google_only?(term)
        term.split(',').length >= 3 && !term.match?(/\d/) && !term.downcase.match?(STREET_ENDING)
      end
    end
  end
end
