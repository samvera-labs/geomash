# frozen_string_literal: true

module Geomash
  class Parser
    # Reads a Bing geocoder answer. Limited to United States places: international
    # results are inaccurate.
    module Bing
      COUNTRY = 'United States'

      module_function

      # The parts of the first result, or {} when there is none that can be used.
      def parts(results)
        return {} if results.blank?

        data = results.first.data
        address = data['address']
        return {} unless address['countryRegion'] == COUNTRY
        # A neighborhood comes without a city; Google handles those better.
        return {} if data['entityType'] == 'Neighborhood'

        street_parts(data).merge(country_part: COUNTRY,
                                 state_part: Constants::STATE_ABBR[address['adminDistrict']],
                                 city_part: address['locality'])
      end

      def street_parts(data)
        street = data['address']['addressLine']
        return {} if street.blank?

        latitude, longitude = data['geocodePoints'].first['coordinates'].values_at(0, -1)
        { term_differs_from_tgn: true, street_part: street, coords: Coordinates.build(latitude, longitude) }
      end
    end
  end
end
