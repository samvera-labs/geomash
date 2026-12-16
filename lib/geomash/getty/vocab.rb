# frozen_string_literal: true

require 'uri'

module Geomash
  module Getty
    # The identifiers and URI shapes of Getty's vocabularies (AAT concepts and
    # TGN places) in one place, so the rest of Getty never spells an id, a URI
    # pattern or the place URL itself.
    #
    # Ids are plain digit Strings throughout (AAT ids such as '300000776', TGN
    # ids such as '7007517'). Everything here is pure data and string handling;
    # nothing makes a request.
    module Vocab
      # -- AAT concepts used to read a Linked Art place document ---------------

      # Marks a Name as the place's preferred term.
      PREFERRED_TERM = '300404670'
      # "place types": the concept that classifies the real place-type concepts
      # (state, county, inhabited place, ...) among a place's other types.
      PLACE_TYPES = '300435109'
      # Marks one of a place's types as the preferred one.
      PREFERRED_PLACE_TYPE = '300460407'
      # Marks one of a place's parents as the preferred one.
      PREFERRED_PARENT = '300449152'
      # Languages of Name entries.
      ENGLISH = '300388277'
      PINYIN = '300388118' # Chinese (transliterated Pinyin without tones)

      # -- the top of the TGN hierarchy (TGN 1000000, reported as "World") ----

      # "facets": the top-level classification of the TGN root. It has no
      # +hier_geo+ key; callers report it as the non-hierarchical "World".
      WORLD_FACET = '300386699'
      # "hierarchy roots": the place type of the TGN root.
      HIERARCHY_ROOT = '300387516'

      # "national districts": the District of Columbia is a state, any other
      # national district is a territory. The only place type whose +hier_geo+
      # key depends on the place's label, so it is handled in code rather than
      # in the table.
      NATIONAL_DISTRICT = '300387081'

      # -- place-type id lists for label searches (see Getty::IdLookup) -------

      COUNTRY_TYPES = %w[300128207].freeze
      # State, national district.
      US_STATE_TYPES = %w[300000776 300387081].freeze
      # Province, region, department, ... as listed in the original lookup.
      # Inhabited places are left out on purpose: they matched two places for
      # the 15th district of Vienna.
      OTHER_STATE_TYPES = %w[300000774 300000772 300235093 300135982 300387176 300387122
                             300000776 300236112 300387506 300265612 300387081].freeze
      # Inhabited places.
      CITY_TYPES = %w[300008347].freeze
      NEIGHBORHOOD_TYPES = %w[300000745].freeze
      # Second chance for a neighborhood: an inhabited place also counts.
      NEIGHBORHOOD_OR_PLACE_TYPES = %w[300000745 300008347].freeze

      # -- place type => hier_geo key ------------------------------------------

      DISTRICT_OF_COLUMBIA = 'District of Columbia'

      # hier_geo key => AAT place-type ids. One table for both the place itself
      # and its ancestors. Each group is annotated with the AAT terms.
      HIER_KEY_GROUPS = {
        # inhabited places, cities
        city: %w[300008347 300008389],
        # neighborhoods, parishes, parts of inhabited places
        city_section: %w[300000745 300000778 300387331],
        continent: %w[300128176],
        # nations, autonomous areas, countries
        country: %w[300128207 300387130 300387506],
        province: %w[300000774],
        # regions, unions, semi-independent political entities,
        # autonomous communities, autonomous regions
        region: %w[300236112 300182722 300387194 300387052 300387113 300387107],
        # states, departments, governorates
        state: %w[300000776 300000772 300235093],
        # territories, dependent states, union territories
        territory: %w[300135982 300387176 300387122],
        # counties, parishes, unitary authorities
        county: %w[300000771 300387092 300387071],
        island: %w[300008791 300387062],
        # general regions, administrative divisions, island groups, mountain
        # ranges and systems, nature reserves, peninsulas, regional divisions,
        # sand bars, senatorial districts, subdivisions, valleys, districts...
        area: %w[300387575 300387346 300167671 300387178 300387082 300387173
                 300055621 300386853 300386831 300386832 300008178 300008804
                 300387131 300132348 300387085 300387198 300008761 300387064
                 300000705]
      }.freeze

      # AAT place-type id => hier_geo key (the inverse of HIER_KEY_GROUPS).
      HIER_KEY_BY_TYPE = HIER_KEY_GROUPS.each_with_object({}) do |(key, ids), table|
        ids.each { |id| table[id.freeze] = key }
      end.freeze

      # -- URIs -----------------------------------------------------------------

      # The namespaces Getty's own documents and SPARQL data use for the two
      # vocabularies (the public place URL is +place_url+).
      AAT_NAMESPACE = 'http://vocab.getty.edu/aat/'
      TGN_NAMESPACE = 'http://vocab.getty.edu/tgn/'

      TGN_URI_ID = %r{/tgn/(\d+)\z}
      AAT_URI_ID = %r{/aat/(\d+)\z}
      NUMERIC_ID = /\A\d+\z/
      TOP_TYPES = [WORLD_FACET, HIERARCHY_ROOT].freeze
      private_constant :DISTRICT_OF_COLUMBIA, :HIER_KEY_GROUPS, :TGN_URI_ID, :AAT_URI_ID, :NUMERIC_ID,
                       :TOP_TYPES

      # @param uri [String, nil] e.g. +http://vocab.getty.edu/tgn/7013445+
      # @return [String, nil] the TGN id digits, or nil when +uri+ is not a TGN URI
      def self.tgn_id(uri)
        uri.is_a?(String) ? TGN_URI_ID.match(uri)&.captures&.first : nil
      end

      # @param uri [String, nil] e.g. +http://vocab.getty.edu/aat/300000776+
      # @return [String, nil] the AAT id digits, or nil when +uri+ is not an AAT URI
      def self.aat_id(uri)
        uri.is_a?(String) ? AAT_URI_ID.match(uri)&.captures&.first : nil
      end

      # @param id [String] a numeric TGN id
      # @return [String] e.g. +http://vocab.getty.edu/tgn/7013445+, the inverse of +tgn_id+
      def self.tgn_uri(id)
        "#{TGN_NAMESPACE}#{id}"
      end

      # @param id [String] a numeric AAT id
      # @return [String] e.g. +http://vocab.getty.edu/aat/300000776+, the inverse of +aat_id+
      def self.aat_uri(id)
        "#{AAT_NAMESPACE}#{id}"
      end

      # True when +value+ (converted to a String) is one or more ASCII digits and
      # nothing else.
      def self.numeric_id?(value)
        NUMERIC_ID.match?(value.to_s)
      end

      # The public Linked Art document URL of a place.
      # @param id [String] a numeric TGN id
      def self.place_url(id)
        "#{Getty::TGN_URL}/#{id}"
      end

      # The inverse of +place_url+: the TGN id digits when +url+ is exactly the
      # public place URL of one id (https, data.getty.edu, no leading zero, no
      # userinfo, port, query or fragment), nil for anything else.
      # @param url [String, nil]
      def self.place_url_id(url)
        return unless url.is_a?(String) && URI.parse(url).is_a?(URI::HTTPS)

        id = tgn_id(url)
        id if id && !id.start_with?('0') && url == place_url(id)
      rescue URI::Error
        nil
      end

      # True for the place types of the top of the TGN hierarchy (World facet or
      # hierarchy root).
      def self.top_type?(type_id)
        TOP_TYPES.include?(type_id.to_s)
      end

      # @param type_id [String, Integer, nil] numeric AAT id of the place type
      # @param label [String, nil] the place's label (only used for national districts)
      # @return [Symbol, nil] the +hier_geo+ key, or nil when the type is unmapped
      def self.hier_key(type_id, label = nil)
        id = type_id.to_s
        return label == DISTRICT_OF_COLUMBIA ? :state : :territory if id == NATIONAL_DISTRICT

        HIER_KEY_BY_TYPE[id]
      end
    end
  end
end
