# frozen_string_literal: true

require 'test_helper'

class GettyClientTest < ActiveSupport::TestCase
  Client = Geomash::Getty::Client

  PLACE_ID = '7013445'
  TGN_URL = Geomash::Getty::TGN_URL
  SPARQL_URL = Geomash::Getty::SPARQL_URL
  PLACE_URL = "#{TGN_URL}/#{PLACE_ID}".freeze
  SECRET_QUERY = 'SELECT ?s WHERE { ?s rdfs:label "needle-in-query" }'
  PLACE_DOC = { '@id' => PLACE_URL, 'type' => 'Place' }.freeze
  SPARQL_DOC = { 'results' => { 'bindings' => [{ 's' => { 'value' => 'x' } }] } }.freeze
  EMPTY_SPARQL_DOC = { 'results' => { 'bindings' => [] } }.freeze

  def setup
    super
    Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new
    @delays = Queue.new
    @sleeper = ->(seconds) { @delays << seconds }
  end

  def teardown
    Geomash.cache_store = nil
    super
  end

  def recorded_delays
    [].tap { |all| all << @delays.pop until @delays.empty? }
  end

  def json_response(doc, status: 200, headers: {})
    { status: status, body: JSON.generate(doc), headers: headers }
  end

  def stub_place(id = PLACE_ID)
    stub_request(:get, "#{TGN_URL}/#{id}")
  end

  def test_get_place_returns_parsed_json_and_sends_ld_json_accept
    stub = stub_place.with(headers: { 'Accept' => 'application/ld+json' }).to_return(json_response(PLACE_DOC))

    assert_equal PLACE_DOC, Client.get_place(PLACE_ID, sleeper: @sleeper)
    assert_requested stub, times: 1
  end

  def test_get_place_accepts_integer_id
    stub_place.to_return(json_response(PLACE_DOC))

    assert_equal PLACE_DOC, Client.get_place(PLACE_ID.to_i, sleeper: @sleeper)
  end

  def test_get_place_rejects_non_numeric_id_without_a_request
    ['', 'abc', '70 13', '7013445/../x', " #{PLACE_ID}", "#{PLACE_ID}\n", nil].each do |bad|
      assert_raises(ArgumentError) { Client.get_place(bad, sleeper: @sleeper) }
    end
    assert_not_requested :any, /getty\.edu/
  end

  def test_sparql_posts_query_form_field_and_accepts_results_json
    stub = stub_request(:post, SPARQL_URL)
           .with(body: { 'query' => SECRET_QUERY }, headers: { 'Accept' => 'application/sparql-results+json' })
           .to_return(json_response(SPARQL_DOC))

    assert_equal SPARQL_DOC, Client.sparql(SECRET_QUERY, sleeper: @sleeper)
    assert_requested stub, times: 1
  end

  def test_404_raises_not_found_and_is_not_retried
    stub = stub_place.to_return(status: 404)

    assert_raises(Geomash::Getty::NotFoundError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }
    assert_requested stub, times: 1
    assert_empty recorded_delays
  end

  def test_404_is_negative_cached
    stub = stub_place.to_return(status: 404)

    2.times do
      assert_raises(Geomash::Getty::NotFoundError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }
    end
    assert_requested stub, times: 1
  end

  def test_503_then_200_retries_and_succeeds
    stub = stub_place.to_return(status: 503).then.to_return(json_response(PLACE_DOC))

    assert_equal PLACE_DOC, Client.get_place(PLACE_ID, sleeper: @sleeper)
    assert_requested stub, times: 2
    delays = recorded_delays

    assert_equal 1, delays.size
    assert_includes 0.0..Client::MAX_DELAY, delays.first
  end

  def test_retry_after_header_is_honored_up_to_max_delay
    stub_place.to_return(status: 429, headers: { 'Retry-After' => '3' }).then.to_return(json_response(PLACE_DOC))
    Client.get_place(PLACE_ID, sleeper: @sleeper)

    assert_equal [3.0], recorded_delays

    Geomash.cache_store.clear
    stub_place.to_return(status: 503, headers: { 'Retry-After' => Client::MAX_DELAY.to_i.to_s })
              .then.to_return(json_response(PLACE_DOC))
    Client.get_place(PLACE_ID, sleeper: @sleeper)

    assert_equal [Client::MAX_DELAY], recorded_delays
  end

  def test_retry_after_above_max_delay_gives_up_without_retrying_or_sleeping
    stub = stub_place.to_return(status: 503, headers: { 'Retry-After' => '600' })
                     .then.to_return(json_response(PLACE_DOC))

    error = assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }

    assert_requested stub, times: 1
    assert_empty recorded_delays
    assert_equal 'Getty request failed (HTTP 503)', error.message
    refute_includes error.message, '600'
    refute_includes error.message, 'Retry'
  end

  def test_a_failure_with_a_long_retry_after_is_not_cached
    stub_place.to_return(status: 429, headers: { 'Retry-After' => '9' }).then.to_return(json_response(PLACE_DOC))

    assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }
    assert_equal PLACE_DOC, Client.get_place(PLACE_ID, sleeper: @sleeper)
  end

  def test_unparseable_retry_after_falls_back_to_backoff
    stub_place.to_return(status: 503, headers: { 'Retry-After' => 'Wed, 21 Oct 2026 07:28:00 GMT' })
              .then.to_return(json_response(PLACE_DOC))
    Client.get_place(PLACE_ID, sleeper: @sleeper)
    delays = recorded_delays

    assert_equal 1, delays.size
    assert_includes 0.0..Client::BASE_DELAY, delays.first
  end

  def test_exhausted_retries_raise_unavailable_with_generic_message
    stub = stub_request(:post, SPARQL_URL).to_return(status: 503)

    error = assert_raises(Geomash::Getty::UnavailableError) { Client.sparql(SECRET_QUERY, sleeper: @sleeper) }

    assert_requested stub, times: Client::MAX_ATTEMPTS
    assert_includes error.message, '503'
    refute_includes error.message, 'needle-in-query'
    refute_includes error.message, 'SELECT'
    refute_includes error.message, 'getty.edu'
    assert_equal Client::MAX_ATTEMPTS - 1, recorded_delays.size
  end

  def test_non_retryable_status_raises_immediately
    stub = stub_place.to_return(status: 400)

    error = assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }

    assert_includes error.message, '400'
    assert_requested stub, times: 1
    assert_empty recorded_delays
  end

  def test_timeout_is_retried
    stub = stub_place.to_timeout.then.to_return(json_response(PLACE_DOC))

    assert_equal PLACE_DOC, Client.get_place(PLACE_ID, sleeper: @sleeper)
    assert_requested stub, times: 2
  end

  # Label searches over a large part of the tree can take tens of seconds, so
  # SPARQL gets a longer timeout than a single place document.
  def test_sparql_uses_the_longer_timeout_and_place_documents_the_shorter
    assert_operator Client::SPARQL_TIMEOUT, :>, Client::TIMEOUT
    assert_equal 45, Client::SPARQL_TIMEOUT
    assert_equal 20, Client::TIMEOUT
    stub_request(:post, SPARQL_URL).to_return(json_response(SPARQL_DOC))
    stub_place.to_return(json_response(PLACE_DOC))

    timeouts = capture_request_timeouts do
      Client.sparql(SECRET_QUERY, sleeper: @sleeper)
      Client.get_place(PLACE_ID, sleeper: @sleeper)
    end

    assert_equal [['POST', Client::SPARQL_TIMEOUT], ['GET', Client::TIMEOUT]], timeouts
  end

  def capture_request_timeouts
    seen = []
    hook = lambda do |request|
      seen << [request.options[:method].to_s.upcase, request.options[:timeout]]
      true # let the request continue
    end
    # First in line: WebMock's own before-hook answers stubbed requests and stops the chain.
    Typhoeus.before.unshift(hook)
    yield
    seen
  ensure
    Typhoeus.before.delete(hook)
  end

  def test_persistent_timeout_raises_unavailable
    stub_place.to_timeout

    error = assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }

    assert_includes error.message, 'timeout'
    refute_includes error.message, PLACE_ID
  end

  def test_invalid_json_raises_unavailable_and_is_not_cached
    stub_place.to_return(status: 200, body: '<html>needle</html>').then.to_return(json_response(PLACE_DOC))

    error = assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }

    assert_includes error.message, 'invalid JSON'
    assert_nil error.cause
    refute_includes error.full_message, 'needle'
    assert_equal PLACE_DOC, Client.get_place(PLACE_ID, sleeper: @sleeper)
  end

  def test_invalid_json_from_sparql_carries_no_cause_or_body
    stub_request(:post, SPARQL_URL).to_return(status: 200, body: "<html>needle #{SECRET_QUERY}</html>")

    error = assert_raises(Geomash::Getty::UnavailableError) { Client.sparql(SECRET_QUERY, sleeper: @sleeper) }

    assert_nil error.cause
    refute_includes error.full_message, 'needle'
  end

  def test_non_object_json_raises_unavailable_without_cause
    stub_place.to_return(status: 200, body: '["needle"]')

    error = assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }

    assert_nil error.cause
    refute_includes error.full_message, 'needle'
  end

  def test_sparql_404_is_unavailable_without_cause
    stub_request(:post, SPARQL_URL).to_return(status: 404)

    error = assert_raises(Geomash::Getty::UnavailableError) { Client.sparql(SECRET_QUERY, sleeper: @sleeper) }

    assert_includes error.message, '404'
    assert_nil error.cause
  end

  def test_retries_exhausted_and_timeout_errors_carry_no_cause
    stub_place.to_return(status: 503)
    error = assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }

    assert_nil error.cause

    stub_place('7013446').to_timeout
    error = assert_raises(Geomash::Getty::UnavailableError) { Client.get_place('7013446', sleeper: @sleeper) }

    assert_nil error.cause
  end

  FailingRequest = Struct.new(:message) do
    def run = raise(StandardError, message)
  end

  def test_unexpected_error_from_the_http_layer_becomes_generic_unavailable
    marker = "needle-#{SECRET_QUERY}"
    swap_singleton(Typhoeus::Request, :new, ->(*) { FailingRequest.new(marker) }) do
      error = assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }

      assert_nil error.cause
      refute_includes error.full_message, 'needle'
      refute_includes error.full_message, PLACE_ID

      error = assert_raises(Geomash::Getty::UnavailableError) { Client.sparql(SECRET_QUERY, sleeper: @sleeper) }

      assert_nil error.cause
      refute_includes error.full_message, 'needle'
    end
  end

  def test_unexpected_error_from_the_http_layer_is_not_retried_or_cached
    calls = 0
    counting = lambda do |*|
      calls += 1
      FailingRequest.new('needle')
    end

    swap_singleton(Typhoeus::Request, :new, counting) do
      assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }
    end

    assert_equal 1, calls
    stub_place.to_return(json_response(PLACE_DOC))

    assert_equal PLACE_DOC, Client.get_place(PLACE_ID, sleeper: @sleeper)
  end

  def test_json_parse_failure_on_an_invalid_body_becomes_generic_unavailable
    stub_place.to_return(status: 200, body: "{\"needle\": \"\xFF\"}".b)
    raising = ->(*) { raise EncodingError, 'needle-bad-bytes' }
    swap_singleton(JSON, :parse, raising) do
      error = assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }

      assert_nil error.cause
      refute_includes error.full_message, 'needle'
    end
  end

  def test_failures_are_not_cached
    stub = stub_place.to_return(status: 503).times(Client::MAX_ATTEMPTS).then.to_return(json_response(PLACE_DOC))

    assert_raises(Geomash::Getty::UnavailableError) { Client.get_place(PLACE_ID, sleeper: @sleeper) }
    assert_equal PLACE_DOC, Client.get_place(PLACE_ID, sleeper: @sleeper)
    assert_requested stub, times: Client::MAX_ATTEMPTS + 1
  end

  def test_success_is_cached_second_call_makes_no_request
    stub = stub_place.to_return(json_response(PLACE_DOC))

    2.times { assert_equal PLACE_DOC, Client.get_place(PLACE_ID, sleeper: @sleeper) }
    assert_requested stub, times: 1
  end

  def test_sparql_success_is_cached_by_query
    stub = stub_request(:post, SPARQL_URL).to_return(json_response(SPARQL_DOC))

    2.times { assert_equal SPARQL_DOC, Client.sparql(SECRET_QUERY, sleeper: @sleeper) }
    assert_requested stub, times: 1
  end

  def test_empty_sparql_result_uses_the_empty_ttl
    stub = stub_request(:post, SPARQL_URL).to_return(json_response(EMPTY_SPARQL_DOC))
    Client.sparql(SECRET_QUERY, sleeper: @sleeper)
    Client.sparql(SECRET_QUERY, sleeper: @sleeper)

    assert_requested stub, times: 1

    travel(Geomash::Cache.empty_ttl + 60) { Client.sparql(SECRET_QUERY, sleeper: @sleeper) }

    assert_requested stub, times: 2
  end

  def test_non_empty_sparql_result_outlives_the_empty_ttl
    stub = stub_request(:post, SPARQL_URL).to_return(json_response(SPARQL_DOC))
    Client.sparql(SECRET_QUERY, sleeper: @sleeper)

    travel(Geomash::Cache.empty_ttl + 60) { Client.sparql(SECRET_QUERY, sleeper: @sleeper) }

    assert_requested stub, times: 1
  end

  def test_user_agent_is_generic
    expected = "geomash/#{Geomash::VERSION}"
    stub = stub_place.with(headers: { 'User-Agent' => expected }).to_return(json_response(PLACE_DOC))

    Client.get_place(PLACE_ID, sleeper: @sleeper)

    assert_requested stub, times: 1
  end

  # -- redirects ---------------------------------------------------------------

  def redirect_to(location, status: 301)
    { status: status, headers: location.nil? ? {} : { 'Location' => location } }
  end

  def capture_warnings(&)
    warnings = []
    logger = Object.new
    logger.define_singleton_method(:warn) { |message| warnings << message }
    swap_singleton(Geomash, :logger, -> { logger }, &)
    warnings
  end

  def test_redirect_to_another_tgn_place_is_followed_once
    first = stub_place('1').to_return(redirect_to("#{TGN_URL}/2"))
    second = stub_place('2').to_return(json_response(PLACE_DOC))

    assert_equal PLACE_DOC, Client.get_place('1', sleeper: @sleeper)
    assert_requested first, times: 1
    assert_requested second, times: 1
    assert_requested :any, /getty\.edu/, times: 2
  end

  def test_followed_redirect_is_cached_under_the_requested_id
    first = stub_place('1').to_return(redirect_to("#{TGN_URL}/2"))
    second = stub_place('2').to_return(json_response(PLACE_DOC))

    2.times { assert_equal PLACE_DOC, Client.get_place('1', sleeper: @sleeper) }
    assert_requested first, times: 1
    assert_requested second, times: 1
  end

  def test_redirect_elsewhere_is_not_found_and_negatively_cached
    stub = stub_place('1').to_return(redirect_to('https://example.test/x'))

    2.times do
      assert_raises(Geomash::Getty::NotFoundError) { Client.get_place('1', sleeper: @sleeper) }
    end
    assert_requested stub, times: 1
    assert_requested :any, /.*/, times: 1
  end

  def test_redirect_chain_is_not_followed_twice
    first = stub_place('1').to_return(redirect_to("#{TGN_URL}/2"))
    second = stub_place('2').to_return(redirect_to("#{TGN_URL}/3"))
    third = stub_place('3').to_return(json_response(PLACE_DOC))

    assert_raises(Geomash::Getty::NotFoundError) { Client.get_place('1', sleeper: @sleeper) }
    assert_requested first, times: 1
    assert_requested second, times: 1
    assert_not_requested third
    assert_raises(Geomash::Getty::NotFoundError) { Client.get_place('1', sleeper: @sleeper) }
    assert_requested first, times: 1
  end

  def test_redirect_is_never_logged_as_unavailable
    stub_place('1').to_return(redirect_to('https://example.test/secret-location'))
    stub_place('2').to_return(redirect_to("#{TGN_URL}/3"))
    stub_place('3').to_return(redirect_to("#{TGN_URL}/4"))

    warnings = capture_warnings do
      assert_raises(Geomash::Getty::NotFoundError) { Client.get_place('1', sleeper: @sleeper) }
      assert_raises(Geomash::Getty::NotFoundError) { Client.get_place('2', sleeper: @sleeper) }
    end

    assert_empty warnings
    assert_empty recorded_delays
  end

  def test_sparql_redirect_is_unavailable_not_retried_and_not_logged
    stub = stub_request(:post, SPARQL_URL).to_return(redirect_to("#{TGN_URL}/2", status: 307))
    error = nil
    warnings = capture_warnings do
      error = assert_raises(Geomash::Getty::UnavailableError) { Client.sparql(SECRET_QUERY, sleeper: @sleeper) }
    end

    assert_nil error.cause
    refute_includes error.full_message, 'needle-in-query'
    refute_includes error.full_message, 'getty.edu'
    assert_empty warnings
    assert_empty recorded_delays
    assert_requested stub, times: 1
    assert_requested :any, /.*/, times: 1
  end

  def test_redirect_with_a_query_string_is_not_found
    stub_place('1').to_return(redirect_to("#{TGN_URL}/2?x=1"))
    target = stub_place('2').to_return(json_response(PLACE_DOC))

    assert_raises(Geomash::Getty::NotFoundError) { Client.get_place('1', sleeper: @sleeper) }
    assert_not_requested target
  end

  def test_redirect_to_other_url_shapes_is_not_found_without_a_second_request
    [
      'http://data.getty.edu/vocab/tgn/2',
      '/vocab/tgn/2',
      'vocab/tgn/2',
      'https://data.getty.edu:8443/vocab/tgn/2',
      'https://user@data.getty.edu/vocab/tgn/2',
      "#{TGN_URL}/2#frag",
      'https://data.getty.edu/vocab/aat/2',
      "#{TGN_URL}/abc",
      "#{TGN_URL}/2/",
      'https://other.getty.edu/vocab/tgn/2',
      'https://data.getty.edu.example.test/vocab/tgn/2',
      "#{TGN_URL}/2 ",
      'ht!tp://%%%',
      ''
    ].each_with_index do |location, index|
      id = (100 + index).to_s
      stub_place(id).to_return(redirect_to(location))

      assert_raises(Geomash::Getty::NotFoundError, location) { Client.get_place(id, sleeper: @sleeper) }
      assert_requested :get, "#{TGN_URL}/#{id}", times: 1
    end
    assert_not_requested :get, "#{TGN_URL}/2"
  end

  def test_redirect_without_a_location_is_not_found
    stub = stub_place('1').to_return(redirect_to(nil))

    assert_raises(Geomash::Getty::NotFoundError) { Client.get_place('1', sleeper: @sleeper) }
    assert_requested stub, times: 1
  end

  def test_redirect_errors_never_include_the_location
    location = 'https://example.test/needle-location'
    stub_place('1').to_return(redirect_to(location))
    stub_place('2').to_return(redirect_to("#{TGN_URL}/3"))
    stub_place('3').to_return(redirect_to(location))

    %w[1 2].each do |id|
      error = assert_raises(Geomash::Getty::NotFoundError) { Client.get_place(id, sleeper: @sleeper) }

      refute_includes error.full_message, 'needle-location'
      refute_includes error.full_message, 'example.test'
      assert_nil error.cause
    end
  end

  def test_followed_request_is_retried_like_any_other
    stub_place('1').to_return(redirect_to("#{TGN_URL}/2"))
    target = stub_place('2').to_return(status: 503).then.to_return(json_response(PLACE_DOC))

    assert_equal PLACE_DOC, Client.get_place('1', sleeper: @sleeper)
    assert_requested target, times: 2
    assert_equal 1, recorded_delays.size
  end

  def test_followed_request_that_stays_unavailable_is_not_cached
    stub_place('1').to_return(redirect_to("#{TGN_URL}/2"))
    stub_place('2').to_return(status: 503).times(Client::MAX_ATTEMPTS).then.to_return(json_response(PLACE_DOC))

    assert_raises(Geomash::Getty::UnavailableError) { Client.get_place('1', sleeper: @sleeper) }
    assert_equal PLACE_DOC, Client.get_place('1', sleeper: @sleeper)
  end

  def test_followed_request_that_gives_up_carries_no_redirect_in_its_cause_chain
    stub_place('1').to_return(redirect_to("#{TGN_URL}/2"))
    stub_place('2').to_return(status: 503)

    error = assert_raises(Geomash::Getty::UnavailableError) { Client.get_place('1', sleeper: @sleeper) }

    assert_nil error.cause
    refute_includes error.full_message, 'tgn/2'
    assert_includes error.message, '503'
  end

  def test_followed_request_answered_with_404_is_not_found
    stub_place('1').to_return(redirect_to("#{TGN_URL}/2"))
    stub_place('2').to_return(status: 404)

    assert_raises(Geomash::Getty::NotFoundError) { Client.get_place('1', sleeper: @sleeper) }
  end

  def test_concurrent_callers_each_retry_independently
    ids = (7_000_001..7_000_008).map(&:to_s)
    ids.each do |id|
      stub_place(id).to_return(status: 503).then.to_return(json_response({ '@id' => id }))
    end

    results = {}
    lock = Mutex.new
    threads = ids.map do |id|
      Thread.new do
        doc = Client.get_place(id, sleeper: @sleeper)
        lock.synchronize { results[id] = doc }
      end
    end

    threads.each { |t| assert t.join(10), 'thread did not finish' }

    assert_equal ids.sort, results.keys.sort
    ids.each do |id|
      assert_equal({ '@id' => id }, results[id])
      assert_requested :get, "#{TGN_URL}/#{id}", times: 2
    end
    delays = recorded_delays

    assert_equal ids.size, delays.size
    assert_operator delays.max, :<=, Client::MAX_DELAY
  end
end
