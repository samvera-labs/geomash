# frozen_string_literal: true

module Geomash
  class Parser
    # The :coords hash every provider reader returns.
    module Coordinates
      module_function

      def build(latitude, longitude)
        { latitude: latitude.to_s, longitude: longitude.to_s, combined: "#{latitude},#{longitude}" }
      end
    end
  end
end
