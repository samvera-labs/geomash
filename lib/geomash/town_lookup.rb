# frozen_string_literal: true

module Geomash
  class TownLookup
    # Returns the TGN id (a String) of the town named in +string+ for the given
    # state, or nil when the state is unknown, the string is blank or no town
    # matches. When several towns match, the longest name wins, so "East Boston"
    # is preferred over "Boston". Only one result is returned.
    def self.state_town_lookup(state_key, string)
      return nil if state_key.blank? || string.blank?

      towns = Geomash::Constants::STATE_TOWN_TGN_IDS[state_key.to_sym]
      return nil unless towns

      towns.select { |town| string.include?(town[:location_name]) }
           .max_by { |town| town[:location_name].length }
           &.fetch(:tgn_id)
    end
  end
end
