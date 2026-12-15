# frozen_string_literal: true

require 'json'
require 'typhoeus'

module Geomash
  module Getty
    # The only code that talks to Getty over the network.
    #
    # Stateless: every call builds its own request and keeps its retry state in
    # local variables, so it is safe to call from any number of threads.
    # Successful responses are cached through Geomash::Cache; errors never are.
    # Nothing that could identify a request (URL, query text, body, headers)
    # is ever put in an exception message or a log line.
    class Client
      MAX_ATTEMPTS = 3
      BASE_DELAY = 0.5
      MAX_DELAY = 8.0
      TIME_BUDGET = 30.0
      TIMEOUT = 20
      # Label searches over a large part of the tree can take tens of seconds.
      SPARQL_TIMEOUT = 45
      CONNECT_TIMEOUT = 10
      RETRYABLE_STATUSES = [429, 502, 503, 504].freeze
      DEFAULT_SLEEPER = ->(seconds) { Kernel.sleep(seconds) }

      GENERIC_FAILURE = 'Getty request failed (unexpected error)'
      INVALID_JSON = 'Getty response was invalid JSON'

      PLACE_ACCEPT = 'application/ld+json'
      SPARQL_ACCEPT = 'application/sparql-results+json'
      USER_AGENT = "geomash/#{Geomash::VERSION}".freeze
      RETRY_AFTER_PATTERN = /\A\d+\z/

      # Stored (briefly) in place of a document Getty does not have, so repeated
      # lookups of a missing id do not hit Getty every time.
      NOT_FOUND_KEY = '__geomash_not_found__'
      NOT_FOUND_MARKER = { NOT_FOUND_KEY => true }.freeze
      PLACE_EMPTY = ->(value) { value.key?(NOT_FOUND_KEY) }
      REDIRECTED = 'Getty request was redirected'
      SPARQL_EMPTY = lambda { |value|
        results = value['results']
        bindings = results['bindings'] if results.is_a?(Hash)
        !bindings.is_a?(Array) || bindings.empty?
      }
      private_constant :TIME_BUDGET, :CONNECT_TIMEOUT, :RETRYABLE_STATUSES, :DEFAULT_SLEEPER,
                       :GENERIC_FAILURE, :INVALID_JSON, :PLACE_ACCEPT, :SPARQL_ACCEPT, :USER_AGENT,
                       :RETRY_AFTER_PATTERN, :NOT_FOUND_KEY, :NOT_FOUND_MARKER, :PLACE_EMPTY, :SPARQL_EMPTY,
                       :REDIRECTED

      class << self
        # Returns the parsed JSON-LD place document for a TGN id.
        # Raises ArgumentError for a non-numeric id (no request is made),
        # NotFoundError on 404 and UnavailableError for any other failure.
        # A redirect to another TGN place document is followed once; any other
        # redirect counts as not found (and is cached as such, like a 404).
        def get_place(tgn_id, sleeper: DEFAULT_SLEEPER)
          id = tgn_id.to_s
          raise ArgumentError, 'TGN id must be numeric' unless Vocab.numeric_id?(id)

          document = Cache.fetch('getty/place', id, empty: PLACE_EMPTY) do
            fetch_place(id, sleeper)
          end
          raise NotFoundError, 'Getty place not found' if PLACE_EMPTY.call(document)

          document
        end

        # Returns the parsed sparql-results+json document for a query.
        # Raises UnavailableError on any failure.
        def sparql(query, sleeper: DEFAULT_SLEEPER)
          Cache.fetch('getty/sparql', query, empty: SPARQL_EMPTY) do
            parse_json(request(:post, Getty::SPARQL_URL, SPARQL_ACCEPT, { query: query }, sleeper, SPARQL_TIMEOUT))
          end
        rescue Redirected
          # Queries are never re-sent to another location. Callers treat any
          # failed query as unavailable.
          raise UnavailableError, REDIRECTED, cause: nil
        rescue NotFoundError
          raise UnavailableError, 'Getty request failed (HTTP 404)', cause: nil
        end

        private

        # A redirect is followed once, and only after the rescue clause of
        # attempt_place has ended, so no exception raised by the followed
        # request has the redirect (or its Location) as its cause.
        def fetch_place(id, sleeper)
          result = attempt_place(id, sleeper)
          return result unless result.is_a?(Redirected)

          target = Vocab.place_url_id(result.location)
          return NOT_FOUND_MARKER unless target

          result = attempt_place(target, sleeper)
          result.is_a?(Redirected) ? NOT_FOUND_MARKER : result
        end

        # The document, NOT_FOUND_MARKER, or (for a 3xx) the Redirected signal
        # itself, returned as a value.
        def attempt_place(id, sleeper)
          parse_json(request(:get, Vocab.place_url(id), PLACE_ACCEPT, nil, sleeper))
        rescue Redirected => e
          e
        rescue NotFoundError
          NOT_FOUND_MARKER
        end

        # Runs one logical request with bounded retries. All retry state is
        # local to this call.
        def request(method, url, accept, body, sleeper, timeout = TIMEOUT)
          attempt = 0
          started_at = now

          loop do
            attempt += 1
            response = perform(method, url, accept, body, timeout)
            return response if success?(response)

            raise_for_not_found_or_redirect(response)

            failure = failure_message(response)
            Geomash.logger&.warn("Getty request failed: status=#{status_label(response)}")
            delay = retry_delay(response, attempt)
            raise UnavailableError, failure unless retry?(response, attempt, delay, now - started_at)

            sleeper.call(delay)
          end
        end

        def perform(method, url, accept, body, timeout)
          options = { method: method, headers: { 'Accept' => accept, 'User-Agent' => USER_AGENT },
                      timeout: timeout, connecttimeout: CONNECT_TIMEOUT, followlocation: false }
          options[:body] = body if body
          Typhoeus::Request.new(url, options).run
        rescue StandardError
          # Whatever the HTTP layer raised may quote the URL, options or body.
          raise UnavailableError, GENERIC_FAILURE, cause: nil
        end

        def success?(response)
          (200..299).cover?(response.code)
        end

        # 404 and 3xx end the request at once: they are neither retried nor
        # logged (a redirect is not an outage).
        def raise_for_not_found_or_redirect(response)
          raise NotFoundError, 'Getty place not found' if response.code == 404
          raise Redirected.new(REDIRECTED, location_of(response)) if (300..399).cover?(response.code)
        end

        def location_of(response)
          response.headers && response.headers['Location']
        end

        def retry?(response, attempt, delay, elapsed)
          retryable?(response) && attempt < MAX_ATTEMPTS && delay <= MAX_DELAY && elapsed + delay <= TIME_BUDGET
        end

        def retryable?(response)
          response.code.zero? || RETRYABLE_STATUSES.include?(response.code)
        end

        # Retry-After in whole seconds wins; a value above MAX_DELAY is returned
        # as it is, so the caller gives up rather than retrying early. Anything
        # else (including the HTTP-date form) falls back to exponential backoff
        # with jitter.
        def retry_delay(response, attempt)
          retry_after = response.headers && response.headers['Retry-After'].to_s.strip
          return retry_after.to_f if retry_after && RETRY_AFTER_PATTERN.match?(retry_after)

          [BASE_DELAY * (2**(attempt - 1)), MAX_DELAY].min * (0.5 + (rand / 2))
        end

        def failure_message(response)
          return "Getty request failed (HTTP #{response.code})" if response.code.positive?

          "Getty request failed (#{response.timed_out? ? 'timeout' : 'connection error'})"
        end

        def status_label(response)
          return response.code if response.code.positive?

          response.timed_out? ? 'timeout' : 'connection_error'
        end

        def parse_json(response)
          document = decode(response.body.to_s)
          raise UnavailableError, INVALID_JSON unless document.is_a?(Hash)

          document
        end

        # Any parser failure (malformed or invalidly encoded body) is reported
        # generically; the parser's own message can quote the body.
        def decode(body)
          JSON.parse(body)
        rescue StandardError
          raise UnavailableError, INVALID_JSON, cause: nil
        end

        def now
          Process.clock_gettime(Process::CLOCK_MONOTONIC)
        end
      end
    end
  end
end
