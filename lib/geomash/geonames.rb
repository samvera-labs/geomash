# frozen_string_literal: true

module Geomash
  # Geonames lookups (hierarchy for an id, id for a parsed place) over the
  # public api.geonames.org web service.
  class Geonames
    BASE_URL = 'http://api.geonames.org'
    MAX_ATTEMPTS = 3
    RETRY_SLEEP = 60 # seconds
    CONNECT_TIMEOUT = 5 # seconds
    TIMEOUT = 20 # seconds, whole request
    NO_RESULTS = '<totalResultsCount>0</totalResultsCount>'

    # What a request produced: the HTTP status (0 when it timed out or never
    # connected) and the body.
    Reply = Struct.new(:code, :body) do
      def failed? = code.zero? || code >= 500
    end
    private_constant :CONNECT_TIMEOUT, :TIMEOUT, :NO_RESULTS

    # Countries the countries gem does not find by the names Geomash produces.
    COUNTRY_CODES = {
      'South Korea' => 'KR',
      'North Korea' => 'KP',
      'Republic of the Congo' => 'CG',
      'U.S. Virgin Islands' => 'VI',
      'The Bahamas' => 'BS'
    }.freeze

    class << self
      def geonames_username
        Geomash.config[:geonames_username] || '<username>'
      end

      def get_geonames_data(geoname_id)
        reply = get('hierarchy', lang: 'en', style: 'FULL', geonameId: geoname_id)
        return {} if reply.failed?

        geonames = Nokogiri::Slop(reply.body).geonames.geoname
        hier_geo = hierarchy_from(geonames)

        { coords: coords_from(geonames.last), hier_geo: hier_geo.presence }
      end

      def geonames_id_from_geo_hash(geo_hash)
        return nil if geonames_username == '<username>'

        geo_hash = geo_hash.clone
        terms = search_terms(geo_hash)
        reply = get('search', lang: 'en', style: 'FULL', q: terms.join(', '), name_equals: terms.first.strip,
                              country: country_code(geo_hash[:country_part]))
        raise 'Geonames server appears to not be responding' if reply.failed?

        parsed_xml = Nokogiri::XML(reply.body)
        raise_on_error_status(parsed_xml)

        if no_results?(parsed_xml)
          retry_without_finest_part(geo_hash)
        else
          geoname_match(parsed_xml, geo_hash)
        end
      end

      private

      # GET +path+ with the username added to +params+, answered from Geomash::Cache
      # when possible. Only a successful answer without an error status is cached
      # (a "no results" answer for the shorter empty TTL), and the cache key
      # never includes the username.
      def get(path, params)
        reply = nil
        body = Cache.fetch('geonames', path, cache_parts(params), empty: ->(text) { text.include?(NO_RESULTS) }) do
          reply = request_with_retries(path, params)
          reply.body if cacheable?(reply)
        end
        body ? Reply.new(200, body) : reply
      end

      # Sorted name=value pairs; a :username in +params+ is left out as well.
      def cache_parts(params)
        params.reject { |name, _value| name.to_s == 'username' }
              .sort_by { |name, _value| name.to_s }.map { |name, value| "#{name}=#{value}" }.join('&')
      end

      def cacheable?(reply)
        reply.code == 200 && !reply.body.include?('<status ')
      end

      # A failed request (500, timeout) is retried after a pause, up to MAX_ATTEMPTS times.
      def request_with_retries(path, params)
        reply = nil

        MAX_ATTEMPTS.times do |attempt|
          sleep(RETRY_SLEEP) if attempt.positive?
          reply = request(path, params)
          break unless reply.failed?
        end

        reply
      end

      # Plain http, as before: the service's https certificate does not verify
      # here, and TLS verification is never switched off. Timeouts keep a stalled
      # server from hanging the caller.
      def request(path, params)
        response = Typhoeus::Request.get("#{BASE_URL}/#{path}",
                                         params: { username: geonames_username }.merge(params),
                                         connecttimeout: CONNECT_TIMEOUT, timeout: TIMEOUT)
        Reply.new(response.code, response.body.to_s)
      end

      # { fcode => toponymName } for each place of the hierarchy. In some cases geonames duplicates the
      # fcode keys (see fcode "area" of hierarchy?geonameId=6947909); a repeat is stored as "<fcode>2".
      def hierarchy_from(geonames)
        geonames.each_with_object({}) do |geoname, hier_geo|
          key = geoname.fcode.text.downcase
          key = "#{key}2" if hier_geo.key?(key.to_sym)
          hier_geo[key.to_sym] = geoname.toponymName.text
        end
      end

      # The last (most specific) place of the hierarchy supplies the coordinates.
      def coords_from(geoname)
        coords = { latitude: geoname.lat.text, longitude: geoname.lng.text }
        coords[:combined] = "#{coords[:latitude]},#{coords[:longitude]}"
        coords[:box] = box_from(geoname)
        coords
      end

      def box_from(geoname)
        { west: geoname.bbox.west.text, north: geoname.bbox.north.text,
          east: geoname.bbox.east.text, south: geoname.bbox.south.text }
      rescue StandardError
        {}
      end

      # Never both neighborhood and city.
      def search_terms(geo_hash)
        [geo_hash[:neighborhood_part].presence || geo_hash[:city_part].presence,
         geo_hash[:state_part].presence,
         geo_hash[:country_part].presence].compact
      end

      def country_code(country)
        COUNTRY_CODES.fetch(country) do
          lookup = ISO3166::Country.find_country_by_any_name(country)
          next lookup.alpha2 if lookup.present?

          Geomash.logger&.warn("WARNING [Geomash]: Could not find Country in geonames for: #{country}")
          ''
        end
      end

      # Generic text only: never the response body or the account name.
      def raise_on_error_status(parsed_xml)
        status = parsed_xml.at_xpath('//status')
        return unless status

        code = status['value'].to_s[/\A\d+\z/]
        raise "Geonames returned an error status#{" (code #{code})" if code}"
      end

      def no_results?(parsed_xml)
        count = parsed_xml.xpath('//totalResultsCount').first
        count.nil? || count.text == '0'
      end

      # Nothing found: try again without the neighborhood, or else without the city.
      def retry_without_finest_part(geo_hash)
        key = %i[neighborhood_part city_part].find { |part| geo_hash[part].present? }
        return nil unless key

        geonames_id_from_geo_hash(geo_hash.merge(key => nil)).presence
      end

      def geoname_match(parsed_xml, geo_hash)
        node = parsed_xml.xpath('//geonames/geoname/geonameId').first
        return nil unless node

        id = node.text
        { id: id,
          rdf: "http://sws.geonames.org/#{id}/about.rdf",
          original_string_differs: Geomash::Standardizer.parsed_and_original_check(geo_hash) }
      end
    end
  end
end
