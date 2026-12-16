# frozen_string_literal: true

require 'geomash/parser/coordinates'
require 'geomash/parser/terms'
require 'geomash/parser/bing'
require 'geomash/parser/mapquest'
require 'geomash/parser/google'

module Geomash
  # Geocodes a free-text place with Mapquest, Bing or Google and returns it as a
  # normalized hash (:city_part, :state_part, :country_part, :street_part, :coords, ...).
  class Parser
    UNSET_MAPQUEST_KEY = '<mapquest_key>'
    UNSET_BING_KEY = '<bing_key>'
    UNSET_GOOGLE_KEY = '<google_key>'
    UNSET_GOOGLE_PREMIER = %w[key client channel].freeze
    # A request that failed on the network is tried this often before giving up.
    MAX_ATTEMPTS = 3
    private_constant :UNSET_MAPQUEST_KEY, :UNSET_BING_KEY, :UNSET_GOOGLE_KEY, :UNSET_GOOGLE_PREMIER, :MAX_ATTEMPTS

    class << self
      def cache_enabled
        Geomash.config[:parser_cache_enabled] || false
      end

      def mapquest_key
        Geomash.config[:mapquest_key] || UNSET_MAPQUEST_KEY
      end

      def bing_key
        Geomash.config[:bing_key] || UNSET_BING_KEY
      end

      def google_key
        Geomash.config[:google_key] || UNSET_GOOGLE_KEY
      end

      def google_premier
        Geomash.config[:google_premier] || UNSET_GOOGLE_PREMIER
      end

      def timeout
        Geomash.config[:timeout]
      end

      # The Geocoder lookup parse_google_api configures (see there).
      def google_lookup_name
        google_premier == UNSET_GOOGLE_PREMIER ? :google : :google_premier
      end

      # NOTE: Limited to only looking at United States places...
      def parse_bing_api(term, parse_term_flag = false)
        # Skip if no bing_key... possibly move this elsewhere?
        return {} if bing_key == UNSET_BING_KEY

        searched = Terms.prepare(term, parse_term_flag)
        # Bing API does badly with parentheses...
        return {} if searched.blank? || searched.match?(/[()]/) || Terms.google_only?(searched)

        configure_geocoder(:bing, api_key: bing_key)
        found = Bing.parts(geocode(:bing, searched))
        found.empty? ? {} : { original_term: term, standardized_term: searched }.merge(found)
      end

      # Mapquest allows unlimited requests - start here?
      # Deprecated: warns once per process, when a request is about to be made.
      def parse_mapquest_api(term, parse_term_flag = false)
        return {} if mapquest_key == UNSET_MAPQUEST_KEY

        searched = Terms.prepare(term, parse_term_flag)
        # Mapquest returns bad data for: Manchester, Mass.
        return {} if searched.blank? || searched.include?('Manchester') || searched.include?('Atlanta, MI')
        # Messed up with just neighborhoods. Example: Hyde Park (Boston, Mass.)
        return {} if Terms.google_only?(searched)

        Deprecation.warn_once(:mapquest, Deprecation::MAPQUEST)
        configure_geocoder(:mapquest, api_key: mapquest_key)
        found = Mapquest.parts(geocode(:mapquest, searched), searched)
        found.empty? ? {} : { original_term: term, standardized_term: searched }.merge(found)
      end

      # Final fallback is google API. The best but we are limited to 2500 requests per day unless we pay the $10k a year premium account...
      def parse_google_api(term, parse_term_flag = false)
        searched = Terms.prepare(term, parse_term_flag)
        # Soviet Union returns back a place in Kazakhstan
        return {} if searched.blank? || searched == 'Soviet Union'

        # FIXME: Handle just a plain 'Korea' better...
        searched = searched.gsub('Korea', 'South Korea') if plain_korea?(searched)
        configure_google
        results = geocode(google_lookup_name, searched)
        narrowed = Google.narrowed_term(results, searched)
        results = ::Geocoder.search(narrowed) if narrowed

        # FIXME: Google free API rate limit is 5 requests / 1 second now (used to be 10). Need a better way to handle this.
        sleep(0.1)
        { original_term: term, standardized_term: searched }.merge(Google.parts(results, searched))
      end

      private

      def plain_korea?(term)
        term.include?('Korea') && !term.include?('South') && !term.include?('North')
      end

      def configure_geocoder(lookup, **settings)
        ::Geocoder.configure(lookup: lookup, timeout: timeout, always_raise: :all, **settings)
      end

      def configure_google
        if google_premier != UNSET_GOOGLE_PREMIER
          configure_geocoder(:google_premier, api_key: google_premier, use_https: true)
        elsif google_key != UNSET_GOOGLE_KEY
          configure_geocoder(:google, api_key: google_key, use_https: true)
        else
          configure_geocoder(:google, api_key: nil)
        end
      end

      # Geocoder.search for +term+, tried MAX_ATTEMPTS times on a network error (then nil).
      def geocode(lookup_name, term)
        attempts = 0
        begin
          attempts += 1
          search_or_expire(lookup_name, term)
        rescue SocketError
          retry if attempts < MAX_ATTEMPTS
        end
      end

      # A failed request leaves nothing cached: the entry is expired whatever the error was.
      def search_or_expire(lookup_name, term)
        completed = false
        results = ::Geocoder.search(term)
        completed = true
        results
      ensure
        expire_cached(lookup_name, term) unless completed
      end

      # Removes the cached response for +term+ from the Geocoder cache of lookup
      # +lookup_name+. A no-op unless parser_cache_enabled is set or when the
      # host app configured no Geocoder cache.
      #
      # Geocoder stores a response under the lookup's own cache key (the request
      # URL without api key / token params), not under Query#url, so that exact
      # key is asked of the lookup. #cache_key is private API of geocoder 1.8.x
      # (a lookup subclass may override it, e.g. google_premier), hence #send.
      #
      # Runs inside rescue blocks, so a failure here is logged generically and
      # never replaces the error being handled.
      def expire_cached(lookup_name, term)
        return unless cache_enabled

        lookup = ::Geocoder::Lookup.get(lookup_name)
        lookup.cache&.expire(lookup.send(:cache_key, ::Geocoder::Query.new(term)))
      rescue StandardError
        Geomash.logger&.warn('Geocoder cache entry could not be expired')
        nil
      end
    end
  end
end
