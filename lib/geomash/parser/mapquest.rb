# frozen_string_literal: true

module Geomash
  class Parser
    # Reads a Mapquest geocoder answer. Only United States places are kept (Google
    # is better with stuff like "Long Binh, Vietnam").
    module Mapquest
      COUNTRY = 'United States'

      module_function

      # The parts of the first result for +term+, or {} when there is none that can be used.
      def parts(results, term)
        return {} if results.blank?

        data = results.first.data
        country = ISO3166::Country.new(data['adminArea1']).iso_short_name
        found = street_parts(data).merge(country_part: country, state_part: state(data, country),
                                         city_part: data['adminArea5'].gsub(' City', '')) # New York City is New York
        usable?(found, term) ? found : {}
      end

      def street_parts(data)
        street = data['street']
        return {} if street.blank?

        { street_part: street, coords: Coordinates.build(data['latLng']['lat'], data['latLng']['lng']) }
      end

      def state(data, country)
        return data['adminArea3'].gsub(' province', '') unless country == COUNTRY

        Constants::STATE_ABBR[data['adminArea3']] || data['adminArea4']
      end

      # A city is required when more than one term was passed in. Fixes: Roxbury, MA
      def usable?(found, term)
        found[:country_part] == COUNTRY && (term.split(',').length < 2 || found[:city_part].present?)
      end
    end
  end
end
