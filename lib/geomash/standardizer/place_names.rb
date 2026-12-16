# frozen_string_literal: true

module Geomash
  class Standardizer
    # The state, state-abbreviation and country names that mark a string as geographic.
    module PlaceNames
      module_function

      # True when any of the (already split and cleaned) +words+ is a place name.
      def any?(words)
        [state_names, state_abbreviations, country_names].any? { |names| (names & words).present? }
      end

      def state_or_country_in?(text)
        include_any?(state_names, text) || include_any?(country_names, text)
      end

      def abbreviation_in?(text)
        include_any?(state_abbreviations, text)
      end

      def include_any?(names, text)
        names.any? { |name| text.include?(name) }
      end

      def state_abbreviations
        @state_abbreviations ||= subdivisions.keys.map { |abbr| " #{abbr}" }.unshift('Mass').freeze
      end

      def state_names
        @state_names ||= subdivisions.values.map { |state| state['name'] }.freeze
      end

      def country_names
        @country_names ||= begin
          names = ISO3166::Country.all.flat_map do |country|
            [country.data['name'].presence, *country.data['unofficial_names']].compact
          end
          # Listed as Korea, Democratic People's Republic Of in the gem
          names.push('North Korea').freeze
        end
      end

      # Countries gem of https://github.com/hexorx/countries
      # (#subdivisions rather than the deprecated #states)
      def subdivisions
        ISO3166::Country.new('US').subdivisions
      end
    end
  end
end
