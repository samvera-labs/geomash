# frozen_string_literal: true

module Geomash
  class Parser
    # Reads a Google geocoder answer.
    #
    # If Google cannot find the street it returns just city/state, e.g. for
    # "Salem Street and Paradise Road, Swampscott, MA, 01907"; it then sets
    # partial_match in the data.
    module Google
      # Terms with these in them are street-like or a place the first part of which matters
      # (a partial match is kept as is). See http://pe.usps.gov/text/pub28/28apc_002.htm
      # FIXME: this breaks Washington DC (Airport)
      KEEP_FIRST_PART = %w[street st. avenue ave. court dr. airport building].freeze
      STREET_TYPES = ['street number', 'route', 'establishment', 'transit_station', 'bus_station'].freeze
      PICARDY_NAMES = ['Nord-Pas-de-Calais Picardie', 'Nord-Pas-de-Calais-Picardie'].freeze

      module_function

      # The term to search again with, or nil when the answer needs no second search.
      # To avoid errors the first part is stripped when the match was partial (or
      # there was no match at all for a longer term).
      def narrowed_term(results, term)
        parts = term.split(',')
        search_again = if results.present?
                         partial_match?(results) && parts.length > 1 && !keep_first_part?(term)
                       else
                         parts.length >= 3
                       end
        parts.drop(1).join(',').strip if search_again
      end

      # The parts of the best result for +standardized_term+ ({} without results).
      def parts(results, standardized_term)
        return {} if results.blank?

        data = results[best_index(results, standardized_term)].data
        found = data['address_components'].each_with_object({}) { |component, parts| assign(parts, component) }
        found[:coords] = coordinates(data) if data['address_components'].any? { |component| street?(component) }
        found[:term_differs_from_tgn] = data['partial_match'] if data['partial_match'].present?
        clean_up(found)
      end

      def partial_match?(results)
        results.first.data['partial_match']
      end

      def keep_first_part?(term)
        lowered = term.downcase
        KEEP_FIRST_PART.any? { |text| lowered.include?(text) }
      end

      # The index of the result to use: the first whose city, else whose state, is in
      # the term (the case of Ho Chi Minh City (Vietnam) resolving to an airport).
      def best_index(results, standardized_term)
        term = Text.ascii(standardized_term)
        components = results.map { |result| result.data['address_components'] }
        components.index { |list| list.any? { |component| city_in?(component, term) } } ||
          components.index { |list| list.any? { |component| state_in?(component, term) } } || 0
      end

      def city_in?(component, term)
        types = component['types']
        types.include?('locality') && term.include?(Text.ascii(component['long_name']))
      end

      def state_in?(component, term)
        types = component['types']
        !types.include?('locality') && types.include?('administrative_area_level_1') &&
          term.include?(Text.ascii(component['long_name']).gsub('-city', ''))
      end

      def street?(component)
        types = component['types']
        types.intersect?(STREET_TYPES) || (types.include?('neighborhood') && !types.include?('political'))
      end

      def coordinates(data)
        location = data['geometry']['location']
        Coordinates.build(location['lat'], location['lng'])
      end

      # Later components of a kind replace earlier ones.
      def assign(parts, component)
        types = component['types']
        name = component['long_name']
        if types.include?('country')
          parts[:country_part] = name.gsub(/ \(.+\)$/, '') # "Macedonia (FYROM)" is "Macedonia"
        elsif types.include?('administrative_area_level_1')
          parts[:state_part] = Text.ascii(name).gsub('-city', '').gsub(' City Province', '') # Sofia, Bulgaria
        elsif types.include?('locality')
          parts[:city_part] = name
        else
          assign_neighborhood(parts, types, name)
        end
      end

      # A sublocality neighborhood takes precedence over a neighborhood (see term 'Roxbury (Boston, Mass.)').
      def assign_neighborhood(parts, types, name)
        if types.include?('sublocality') && types.include?('political')
          parts[:neighborhood_part] ||= name
        elsif types.include?('neighborhood')
          parts[:neighborhood_part] = name
        end
      end

      # Google changed these names twice already...
      def clean_up(found)
        found[:state_part] = 'Picardy' if PICARDY_NAMES.include?(found[:state_part])
        found[:city_part] = 'Washington' if found[:city_part] == 'Washington, D.C.'
        found
      end
    end
  end
end
