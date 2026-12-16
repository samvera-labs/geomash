# frozen_string_literal: true

require 'active_support/core_ext/object/blank'
require 'active_support/core_ext/string/filters'

module Geomash
  module Getty
    # Finds the TGN id for the places in a geo hash (+:country_part+,
    # +:state_part+, +:city_part+, +:neighborhood_part+), going as deep as
    # Getty has a match.
    #
    # Levels run country, state, city, neighborhood. A blank part skips its
    # level (nothing is searched for an empty label). Every search but the
    # country's is limited to the narrowest place already found, because a
    # label search over a large part of the tree is slow on Getty's side.
    #
    # A level that finds nothing sets +:original_string_differs+ and ends the
    # descent; the result then keeps the deepest id found so far.
    #
    # Raises Getty::UnavailableError when Getty cannot be reached; the caller
    # (see Geomash::TGN.tgn_id_from_geo_hash) turns that into nil.
    class IdLookup
      # Getty only knows the United States by its own id.
      US_TGN_ID = '7012149'
      HO_CHI_MINH = 'Hồ Chí Minh'

      # How many parent steps a first-level division may be below its country.
      # This trades coverage for speed: walking every descendant of a whole
      # country timed out (45 s) on Getty's side for the United States, and even
      # 2 steps below Germany took about 16 s. The United States' states are
      # direct children, so 1 step suffices there.
      # Known blind spot: a state-type place deeper than the cap (possible where
      # the first-level divisions are island groups or regions, e.g. Japan) is
      # not found. The lookup then stops at the country with
      # original_string_differs true, and no city is searched.
      US_STATE_DEPTH = 1
      OTHER_STATE_DEPTH = 2

      DEPTH = { country: 1, state: 2, city: 3, neighborhood: 4 }.freeze
      private_constant :US_TGN_ID, :HO_CHI_MINH, :US_STATE_DEPTH, :OTHER_STATE_DEPTH, :DEPTH

      def self.call(geo_hash)
        return unless geo_hash.respond_to?(:[]) && geo_hash.respond_to?(:key?)

        new(geo_hash).call
      end

      def initialize(geo_hash)
        @geo_hash = geo_hash
        @state = clean(geo_hash[:state_part])
        @state = HO_CHI_MINH if @state == 'Ho Chi Minh'
        @city = clean(geo_hash[:city_part])
        @neighborhood = clean(geo_hash[:neighborhood_part])
        @country_entry = Geomash::Constants::COUNTRY_TGN_LOOKUP[geo_hash[:country_part]].presence
        @country = clean(@country_entry&.fetch(:tgn_country_name, nil)) || clean(geo_hash[:country_part])
        @result = nil
        @differs = false
      end

      def call
        country_id = find_country
        return if country_id.nil?

        state_id = find_state(country_id)
        city_id = find_city(country_id, state_id)
        find_neighborhood(country_id, state_id, city_id)

        @result.merge(original_string_differs: @differs || Geomash::Standardizer.parsed_and_original_check(@geo_hash))
      end

      private

      def find_country
        return if @country.nil?

        id = search(@country, Vocab::COUNTRY_TYPES)
        remember(id, :country)
      end

      # nil when there is no state part or no state was found (the latter also
      # flags that the original string is not fully covered).
      def find_state(country_id)
        return if @state.nil?

        types, depth = us? ? [Vocab::US_STATE_TYPES, US_STATE_DEPTH] : [Vocab::OTHER_STATE_TYPES, OTHER_STATE_DEPTH]
        state_id = remember(search(@state, types, within: country_id, max_depth: depth), :state)
        @differs = true if state_id.nil?
        state_id
      end

      # Within the state when the address names one, else within the country
      # (countries with no state breakdown, such as Japan). A state that was
      # named but not found ends the descent.
      def find_city(country_id, state_id)
        return if @city.nil?

        parent = @state ? state_id : country_id
        return if parent.nil?

        # Preferred label first, then any label: "Newton" is an alternate name
        # of Newtown in Massachusetts.
        city_id = remember(search(@city, Vocab::CITY_TYPES, within: parent), :city)
        @differs = true if city_id.nil?
        city_id
      end

      def find_neighborhood(country_id, state_id, city_id)
        return if @neighborhood.nil? || city_id.nil?

        id = search(@neighborhood, Vocab::NEIGHBORHOOD_TYPES, within: city_id)
        # Once more without the city, on the preferred label only, with
        # inhabited places allowed.
        broader = state_id || country_id
        id ||= search(@neighborhood, Vocab::NEIGHBORHOOD_OR_PLACE_TYPES, within: broader, any_label: false)
        @differs = true if remember(id, :neighborhood).nil?
      end

      def us?
        @country_entry && @country_entry[:tgn_id].to_s == US_TGN_ID
      end

      # Preferred label, then (unless +any_label+ is false) any label.
      # +within+ is the narrowest known ancestor; only the country search has none.
      def search(label, types, within: nil, any_label: true, max_depth: nil)
        modes = any_label ? [true, false] : [true]
        modes.each do |preferred_only|
          id = first_id(Sparql.place_search_query(label: label, type_ids: types, within: Array(within),
                                                  preferred_label_only: preferred_only,
                                                  max_depth: max_depth))
          return id if id
        end
        nil
      end

      # The first numeric id in the answer. An any-label search also returns
      # rows where the matching Name node's text came back as +?id+; those are
      # not TGN ids. Client.sparql raises UnavailableError (also for a 404), which
      # ends the whole lookup.
      def first_id(query)
        results = Client.sparql(query)['results']
        rows = results['bindings'] if results.is_a?(Hash)
        return unless rows.is_a?(Array)

        rows.each do |row|
          value = row['id']['value'].to_s if row.is_a?(Hash) && row['id'].is_a?(Hash)
          return value if Vocab.numeric_id?(value)
        end
        nil
      end

      # Keeps the deepest hit; returns the id (nil when there was none).
      def remember(id, level)
        return if id.nil?

        @result = { id: id, rdf: Vocab.place_url(id), parse_depth: DEPTH.fetch(level) }
        id
      end

      def clean(value)
        value.to_s.squish.presence
      end
    end
  end
end
