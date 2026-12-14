# frozen_string_literal: true

require 'json'
require 'geocoder'
require 'countries'
require 'typhoeus'
require 'nokogiri'
require 'htmlentities'
require 'active_support'
require 'active_support/core_ext/string/filters'
require 'active_support/core_ext/enumerable'
require 'active_support/core_ext/hash'

require 'geomash/version'
require 'geomash/deprecation'
require 'geomash/text'
require 'geomash/cache'
require 'geomash/geocoder_cache_store'
require 'geomash/getty'
require 'geomash/constants'
require 'geomash/parser'
require 'geomash/standardizer'
require 'geomash/tgn'
require 'geomash/geonames'
require 'geomash/town_lookup'

module Geomash
  class << self
    # Rails.logger when Rails is loaded, otherwise nil (callers use `&.`).
    def logger
      Rails.logger if rails_responds_to?(:logger)
    end

    # Settings for the current env from config/geomash.yml. A missing file (or
    # an env section absent from it) yields an empty config so every setting
    # falls back to its default; a malformed file still raises.
    def config
      @config ||= load_config
    end

    def app_root
      return @app_root if defined?(@app_root)

      @app_root = (Rails.root if rails_responds_to?(:root)) || (APP_ROOT if defined?(APP_ROOT)) || '.'
    end

    # Rails.env rather than ENV['RAILS_ENV']: forcing the variable made a
    # production Rails console report "test".
    def env
      return @env if defined?(@env)

      @env = (Rails.env if rails_responds_to?(:root)) || 'development'
    end

    def config_path
      File.join(app_root, 'config', 'geomash.yml')
    end

    # Parses +term+ into a hash of its geographic parts and, when a country
    # was found, adds the matching Getty TGN (:tgn) and Geonames (:geonames)
    # entries. A blank term gives {}.
    def parse(term, parse_term = false)
      return {} if term.blank?

      geo_hash = geocode(term, parse_term)
      return geo_hash if geo_hash[:country_part].blank?

      add_tgn(geo_hash)
      geo_hash[:geonames] = Geonames.geonames_id_from_geo_hash(geo_hash)
      geo_hash
    end

    private

    def rails_responds_to?(method_name)
      defined?(Rails) && Rails.respond_to?(method_name)
    end

    def load_config
      return {}.with_indifferent_access unless File.file?(config_path)

      settings = YAML.safe_load_file(config_path, aliases: true, permitted_classes: [Symbol]) || {}
      settings.fetch(env.to_s, nil).to_h.with_indifferent_access
    end

    # The first provider with a result wins; the later ones are not asked.
    def geocode(term, parse_term)
      Parser.parse_mapquest_api(term, parse_term).presence ||
        Parser.parse_bing_api(term, parse_term).presence ||
        Parser.parse_google_api(term, parse_term)
    end

    def add_tgn(geo_hash)
      geo_hash[:tgn] = TGN.tgn_id_from_geo_hash(geo_hash)
      retry_with_entered_names(geo_hash) if tgn_retry_needed?(geo_hash)
    end

    # No match, or one that differs from the original string although a state
    # was given (the geocoder may have respelled the state).
    def tgn_retry_needed?(geo_hash)
      tgn = geo_hash[:tgn]
      tgn.blank? || (tgn[:original_string_differs] && geo_hash[:state_part].present?)
    end

    # Looks the place up again under the names as entered; its match is kept
    # when the first lookup found nothing or the retry matched more levels.
    def retry_with_entered_names(geo_hash)
      entered = Standardizer.try_with_entered_names(geo_hash)
      return if entered.blank?

      entered[:tgn] = TGN.tgn_id_from_geo_hash(entered)
      geo_hash[:tgn] = entered[:tgn] if geo_hash[:tgn].blank? || deeper_match?(entered[:tgn], geo_hash[:tgn])
    end

    def deeper_match?(candidate, current)
      candidate.present? && candidate[:parse_depth] > current[:parse_depth]
    end
  end
end
