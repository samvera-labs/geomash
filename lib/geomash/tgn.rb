# frozen_string_literal: true

require 'active_support/core_ext/object/blank'

module Geomash
  # Public Getty TGN API: place data for a TGN ID and ID lookup from a parsed geo hash.
  class TGN
    # False only when the config explicitly sets tgn_enabled to false.
    def self.tgn_enabled?
      Geomash.config.fetch(:tgn_enabled, true) != false
    end

    class << self
      alias tgn_enabled tgn_enabled?
    end

    # Returns +{ coords:, hier_geo:, non_hier_geo: }+ for a TGN id, or nil when
    # TGN is disabled, the id is not numeric, Getty has no such place, or Getty
    # cannot be reached (nothing partial is ever returned or cached).
    def self.get_tgn_data(tgn_id)
      return unless tgn_enabled?

      id = tgn_id.to_s.strip
      return unless Getty::Vocab.numeric_id?(id)

      # Outermost cache layer: the Client's own cache fetches nest inside it.
      Cache.fetch('tgn/data', id) { build_tgn_data(id) }
    rescue Getty::NotFoundError
      nil
    rescue Getty::UnavailableError
      Geomash.logger&.warn('TGN data unavailable: Getty could not be reached')
      nil
    end

    def self.build_tgn_data(id)
      place = Getty::LinkedArtPlace.new(Getty::Client.get_place(id))
      return if place.label.blank? && place.place_type_id.blank?

      Getty::HierarchyBuilder.call(place, Getty::AncestorResolver.call(place))
    end
    private_class_method :build_tgn_data

    # Returns +{ id:, rdf:, parse_depth:, original_string_differs: }+ for the
    # deepest place Getty has for the geo hash, or nil when TGN is disabled,
    # nothing matched at the country level, or Getty cannot be reached.
    def self.tgn_id_from_geo_hash(geo_hash)
      return unless tgn_enabled?

      Getty::IdLookup.call(geo_hash)
    rescue Getty::UnavailableError
      Geomash.logger&.warn('TGN id lookup unavailable: Getty could not be reached')
      nil
    end
  end
end
