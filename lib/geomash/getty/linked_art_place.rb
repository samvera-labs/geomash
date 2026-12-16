# frozen_string_literal: true

module Geomash
  module Getty
    # Reads one Getty Linked Art place document (a parsed JSON-LD Hash).
    #
    # Pure and offline: it only interprets a Hash and never raises on missing
    # or oddly shaped parts, it answers nil instead.
    class LinkedArtPlace
      NUMBER = '(-?\d*\.?\d+)'
      WKT_POINT = /\A\s*POINT\s*\(\s*#{NUMBER}\s+#{NUMBER}\s*\)\s*\z/i
      LEADING_DOT = /\A(-?)\./
      private_constant :NUMBER, :WKT_POINT, :LEADING_DOT

      # @param document [Hash] parsed JSON-LD place document
      # @raise [ArgumentError] when +document+ is not a Hash
      def initialize(document)
        raise ArgumentError, "expected a Hash document, got #{document.class}" unless document.is_a?(Hash)

        @document = document
      end

      # @return [String, nil] TGN id digits
      def id
        identifier = list(:identified_by).find { |entry| entry.is_a?(Hash) && entry['type'] == 'Identifier' }
        tgn_digits(identifier) || tgn_digits(@document)
      end

      # Preferred-term name: English, then no language, then pinyin, then the
      # first available. Blank values and the literal '-' are ignored.
      # @return [String, nil]
      def label
        candidates = preferred_names.filter_map.with_index do |entry, index|
          text = usable_text(entry['content'])
          [[language_rank(entry), index], text] if text
        end
        candidates.min_by(&:first)&.last
      end

      # True for the top of the TGN hierarchy (TGN 1000000), which Geomash
      # reports as "World". Getty marks it with the World facet as a plain
      # classification and with the hierarchy-root place type.
      # @return [Boolean]
      def world_root?
        concept_ids(@document['classified_as']).include?(Vocab::WORLD_FACET) || place_type_id == Vocab::HIERARCHY_ROOT
      end

      # @return [Hash, nil] +{ latitude:, longitude:, combined: }+ as strings
      def coords
        match = WKT_POINT.match(@document['defined_by']) if @document['defined_by'].is_a?(String)
        return unless match

        longitude, latitude = match.captures.map { |value| value.sub(LEADING_DOT) { "#{Regexp.last_match(1)}0." } }
        { latitude: latitude, longitude: longitude, combined: "#{latitude},#{longitude}" }
      end

      # @return [String, nil] AAT numeric id of the preferred place type, else a non-preferred one
      def place_type_id
        aat_digits(place_type)
      end

      # @return [String, nil] inline label of the same place type
      def place_type_label
        label = place_type&.fetch('_label', nil)
        label if label.is_a?(String) && !label.strip.empty?
      end

      # @return [String, nil] TGN id digits of the preferred parent, else the first parent
      def parent_id
        parents = list(:part_of).grep(Hash)
        preferred = parents.find { |entry| concept_ids(entry['classified_as']).include?(Vocab::PREFERRED_PARENT) }
        tgn_digits(preferred || parents.first)
      end

      private

      def list(key)
        wrap(@document[key.to_s])
      end

      def wrap(value)
        case value
        when Array then value
        when Hash then [value]
        else []
        end
      end

      def concept_ids(value)
        wrap(value).filter_map { |concept| aat_digits(concept) }
      end

      # AAT ids assigned through the entry's +attributed_by+ (a Hash or a list of them).
      def assigned_ids(entry)
        wrap(entry['attributed_by']).flat_map do |attribution|
          attribution.is_a?(Hash) ? concept_ids(attribution['assigned']) : []
        end
      end

      def aat_digits(concept)
        Vocab.aat_id(concept['id']) if concept.is_a?(Hash)
      end

      def tgn_digits(entry)
        Vocab.tgn_id(entry['id']) if entry.is_a?(Hash)
      end

      def usable_text(value)
        return unless value.is_a?(String)

        text = value.strip
        text unless text.empty? || text == '-'
      end

      # -- names ------------------------------------------------------------

      # Getty marks a preferred term either on the Name's classified_as or
      # through an attribution (the form used for language-specific terms).
      def preferred_names
        list(:identified_by).select do |entry|
          entry.is_a?(Hash) && entry['type'] == 'Name' && preferred_term?(entry)
        end
      end

      def preferred_term?(name)
        (concept_ids(name['classified_as']) + assigned_ids(name)).include?(Vocab::PREFERRED_TERM)
      end

      def language_rank(name)
        languages = concept_ids(name['language'])
        if languages.include?(Vocab::ENGLISH) then 0
        elsif languages.empty? then 1
        elsif languages.include?(Vocab::PINYIN) then 2
        else 3
        end
      end

      # -- place types ------------------------------------------------------

      def place_type
        types = place_types
        types.find { |type| preferred_place_type?(type) } || types.first
      end

      def place_types
        list(:classified_as).select do |entry|
          entry.is_a?(Hash) && aat_digits(entry) && concept_ids(entry['classified_as']).include?(Vocab::PLACE_TYPES)
        end
      end

      def preferred_place_type?(type)
        assigned_ids(type).include?(Vocab::PREFERRED_PLACE_TYPE)
      end
    end
  end
end
