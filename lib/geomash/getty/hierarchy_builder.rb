# frozen_string_literal: true

require 'active_support/core_ext/object/blank'
require 'active_support/core_ext/string/inflections'

module Geomash
  module Getty
    # Turns a place and its ancestors into the hash Geomash::TGN.get_tgn_data
    # returns: +{ coords:, hier_geo:, non_hier_geo: }+.
    #
    # * A place whose type maps to a hier_geo key (see Vocab.hier_key) is
    #   recorded there; any other place is non_hier_geo, qualified by its
    #   singularized place-type label (for example "Cape" with qualifier nil
    #   because the value already says so, or "Blue Hills Reservation" with
    #   "reserve").
    # * Ancestors fill the remaining hier_geo keys, nearest first.
    # * Empty parts are nil, never an empty hash.
    class HierarchyBuilder
      WORLD = 'World'
      TRAILING_PARENTHETICAL = / \(.+\)$/
      KEEP_SINGULAR_STEM = %w[caves coves reserves].freeze
      ALREADY_SINGULAR = %w[isthmus].freeze
      ITALIAN_DISTRICTS = %w[rioni quartieri sestieri].freeze
      private_constant :WORLD, :TRAILING_PARENTHETICAL, :KEEP_SINGULAR_STEM,
                       :ALREADY_SINGULAR, :ITALIAN_DISTRICTS

      # @param place [LinkedArtPlace]
      # @param ancestors [Array<Ancestor>] nearest first
      # @return [Hash{Symbol => Hash, nil}]
      def self.call(place, ancestors)
        new(place, ancestors).call
      end

      def initialize(place, ancestors)
        @place = place
        @ancestors = ancestors
        @label = place.label
      end

      def call
        return world_root if @place.world_root?

        hier_geo = {}
        non_hier_geo = add_place(hier_geo)
        add_ancestors(hier_geo)
        { coords: @place.coords, hier_geo: hier_geo.presence, non_hier_geo: non_hier_geo }
      end

      private

      # The root has no geometry, no parents and no hier_geo.
      def world_root
        { coords: nil, hier_geo: nil, non_hier_geo: { value: WORLD, qualifier: nil } }
      end

      # Records the place under its hier_geo key, or returns its non_hier_geo.
      def add_place(hier_geo)
        return if @label.nil?

        key = Getty::Vocab.hier_key(@place.place_type_id, @label)
        return { value: @label, qualifier: qualifier } unless key

        hier_geo[key] = @label
        nil
      end

      def add_ancestors(hier_geo)
        @ancestors.each do |ancestor|
          key = Getty::Vocab.hier_key(ancestor.place_type_id, ancestor.label)
          hier_geo[key] ||= ancestor.label if key
        end
      end

      # "Boston Harbor (harbors)" is no more helpful than "Boston Harbor", so
      # the qualifier is dropped when the value starts or ends with the type
      # word. A type buried elsewhere is kept: "Smoke Hole Caverns" is a cave
      # and "Suez, Isthmus of" is an isthmus, though both contain the letters.
      def qualifier
        type = singular(@place.place_type_label)
        type unless type.nil? || names_type?(type)
      end

      def names_type?(type)
        words = @label.scan(/[[:alnum:]]+/)
        matcher = /\A#{Regexp.escape(type)}s?\z/i
        [words.first, words.last].compact.any? { |word| matcher.match?(word) }
      end

      def singular(type_label)
        return if type_label.nil?

        type = type_label.gsub(TRAILING_PARENTHETICAL, '')
        if type.end_with?('s')
          singular_plural(type)
        elsif ITALIAN_DISTRICTS.include?(type)
          type.sub(/i\z/, 'e')
        else
          type
        end
      end

      # ActiveSupport gets these wrong.
      def singular_plural(type)
        if KEEP_SINGULAR_STEM.include?(type) then type.chomp('s')
        elsif ALREADY_SINGULAR.include?(type) then type
        elsif type == 'isthmuses' then 'isthmus'
        else type.singularize
        end
      end
    end
  end
end
