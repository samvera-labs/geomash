# frozen_string_literal: true

require 'test_helper'

# The happy paths replay answers recorded from the real service
# (test/cassettes/geonames/<test>.yml; re-record with `rake geonames:record`).
# What a recording cannot hold (error answers, timeouts, query shape, caching)
# uses WebMock stubs. The committed test config supplies a dummy username.
class GeonamesTest < ActiveSupport::TestCase
  def setup
    super
    # Answers are cached, so every test starts with its own empty store.
    Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new
  end

  def teardown
    Geomash.cache_store = nil
    super
  end

  def test_geonames_lookup_from_id
    result = with_geonames_cassette('geonames_lookup_from_id') { Geomash::Geonames.get_geonames_data('4984500') }

    assert_equal '45.00473', result[:coords][:latitude]
    assert_equal '-84.14389', result[:coords][:longitude]
    assert_equal '45.00473,-84.14389', result[:coords][:combined]
    assert_equal '-84.18404', result[:coords][:box][:west]
    assert_equal '45.01697', result[:coords][:box][:north]
    assert_equal '-84.11884', result[:coords][:box][:east]
    assert_equal '44.9886', result[:coords][:box][:south]
    # The keys are Geonames feature codes (a repeated code gets a trailing 2).
    assert_equal 'Atlanta', result[:hier_geo][:ppla2] # rubocop:disable Naming/VariableNumber
    assert_equal 'Montmorency County', result[:hier_geo][:adm2] # rubocop:disable Naming/VariableNumber
    assert_equal 'Michigan', result[:hier_geo][:adm1] # rubocop:disable Naming/VariableNumber
    assert_equal 'United States', result[:hier_geo][:pcli]
    assert_equal 'North America', result[:hier_geo][:cont]
    assert_equal 'Earth', result[:hier_geo][:area]
  end

  def test_geonames_id_from_geo_hash
    geo_hash = { city_part: 'Atlanta', state_part: 'Michigan', country_part: 'United States',
                 original_term: 'Atlanta, Mich.', standardized_term: 'Atlanta, Mich.' }

    result = with_geonames_cassette('geonames_id_from_geo_hash') { Geomash::Geonames.geonames_id_from_geo_hash(geo_hash) }

    assert_equal '4984500', result[:id]
    assert_equal 'http://sws.geonames.org/4984500/about.rdf', result[:rdf]
    assert_equal false, result[:original_string_differs]
  end

  def test_geonames_id_from_geo_hash_drops_the_city_when_nothing_matches
    geo_hash = { city_part: 'Nowhereville', state_part: 'Michigan', country_part: 'United States',
                 original_term: 'Nowhereville, Mich.', standardized_term: 'Nowhereville, Mich.' }

    result = with_geonames_cassette('geonames_id_from_geo_hash_drops_the_city_when_nothing_matches') do
      Geomash::Geonames.geonames_id_from_geo_hash(geo_hash)
    end

    # Nothing is named Nowhereville, so the city is dropped and the state matches.
    assert_equal '5001836', result[:id]
    assert_equal 'http://sws.geonames.org/5001836/about.rdf', result[:rdf]
    assert_equal true, result[:original_string_differs]
  end

  STATUS_XML = '<geonames><status message="user marker-user is not authorised" value="10"/></geonames>'
  STATUS_XML_NO_CODE = '<geonames><status message="marker-user over the limit"/></geonames>'
  NOWHERE = { city_part: 'Nowhereville', state_part: 'Michigan', country_part: 'United States',
              original_term: 'Nowhereville, Mich.', standardized_term: 'Nowhereville, Mich.' }.freeze

  def stub_geonames_search_body(body)
    stub_request(:get, %r{\Ahttp://api\.geonames\.org/search}).to_return(status: 200, body: body)
  end

  def test_a_status_error_answer_raises_a_generic_message_with_the_code
    stub_geonames_search_body(STATUS_XML)

    error = assert_raises(RuntimeError) { Geomash::Geonames.geonames_id_from_geo_hash(NOWHERE.dup) }

    assert_equal 'Geonames returned an error status (code 10)', error.message
    refute_includes error.message, 'marker-user'
    refute_includes error.message, 'test-user'
  end

  def test_a_status_error_answer_without_a_code_raises_a_generic_message
    stub_geonames_search_body(STATUS_XML_NO_CODE)

    error = assert_raises(RuntimeError) { Geomash::Geonames.geonames_id_from_geo_hash(NOWHERE.dup) }

    assert_equal 'Geonames returned an error status', error.message
  end

  def test_an_unknown_country_warns_through_the_geomash_logger
    stub_geonames_search_body('<geonames><totalResultsCount>0</totalResultsCount></geonames>')
    warnings = []
    logger = Object.new
    logger.define_singleton_method(:warn) { |message| warnings << message }
    geo_hash = NOWHERE.merge(city_part: nil, state_part: nil, country_part: 'Nowhereland')

    swap_singleton(Geomash, :logger, -> { logger }) do
      Geomash::Geonames.geonames_id_from_geo_hash(geo_hash)
    end

    assert_equal 1, warnings.size
    assert_includes warnings.first, 'Nowhereland'
    refute_includes warnings.first, 'test-user'
  end

  def test_an_unknown_country_needs_no_logger
    stub_geonames_search_body('<geonames><totalResultsCount>0</totalResultsCount></geonames>')
    geo_hash = NOWHERE.merge(city_part: nil, state_part: nil, country_part: 'Nowhereland')

    swap_singleton(Geomash, :logger, -> {}) do
      assert_nil Geomash::Geonames.geonames_id_from_geo_hash(geo_hash)
    end
  end

  EMPTY_SEARCH = '<geonames><totalResultsCount>0</totalResultsCount></geonames>'

  # Registers a stub for +path+ that records the raw query of every request.
  def record_queries(path, body: EMPTY_SEARCH, status: 200)
    queries = []
    stub_request(:get, %r{\Ahttp://api\.geonames\.org/#{path}})
      .with { |request| queries << request.uri.query }
      .to_return(status: status, body: body)
    queries
  end

  def test_the_search_query_is_form_encoded
    queries = record_queries('search')
    geo_hash = NOWHERE.merge(city_part: 'Fish & Chips', state_part: 'New York', country_part: 'United States')

    Geomash::Geonames.geonames_id_from_geo_hash(geo_hash)

    pairs = URI.decode_www_form(queries.first).to_h

    assert_equal({ 'username' => 'test-user', 'lang' => 'en', 'style' => 'FULL',
                   'q' => 'Fish & Chips, New York, United States', 'name_equals' => 'Fish & Chips',
                   'country' => 'US' }, pairs)
    assert_equal pairs.size - 1, queries.first.count('&')
    refute_includes queries.first, ' '
  end

  def test_the_hierarchy_query_carries_the_id_and_the_username
    queries = record_queries('hierarchy', body: geonames_fixture('hierarchy_4984500.xml'))

    Geomash::Geonames.get_geonames_data('4984500')

    assert_equal({ 'username' => 'test-user', 'lang' => 'en', 'style' => 'FULL', 'geonameId' => '4984500' },
                 URI.decode_www_form(queries.first).to_h)
  end

  def test_special_korean_and_congo_names_use_their_country_codes
    { 'South Korea' => 'KR', 'North Korea' => 'KP', 'Republic of the Congo' => 'CG',
      'U.S. Virgin Islands' => 'VI', 'The Bahamas' => 'BS', 'France' => 'FR' }.each do |country, code|
      queries = record_queries('search')
      Geomash::Geonames.geonames_id_from_geo_hash(NOWHERE.merge(city_part: nil, state_part: nil, country_part: country))

      assert_equal code, URI.decode_www_form(queries.last).to_h['country'], country
    end
  end

  def test_a_server_error_hierarchy_answer_is_retried_then_returns_nothing
    record_queries('hierarchy', body: 'oops', status: 500)
    sleeps = []

    result = swap_singleton(Geomash::Geonames, :sleep, ->(seconds) { sleeps << seconds }) do
      Geomash::Geonames.get_geonames_data('4984500')
    end

    assert_empty result
    assert_requested(:get, %r{\Ahttp://api\.geonames\.org/hierarchy}, times: 3)
    assert_equal [60, 60], sleeps
  end

  def test_a_server_error_search_answer_raises_without_the_username
    record_queries('search', body: 'oops', status: 500)

    error = swap_singleton(Geomash::Geonames, :sleep, ->(_seconds) {}) do
      assert_raises(RuntimeError) { Geomash::Geonames.geonames_id_from_geo_hash(NOWHERE.dup) }
    end

    assert_requested(:get, %r{\Ahttp://api\.geonames\.org/search}, times: 3)
    refute_includes error.message, 'test-user'
    refute_includes error.message, 'api.geonames.org'
  end

  def test_the_username_never_appears_in_logged_or_raised_text
    texts = []
    logger = Object.new
    logger.define_singleton_method(:warn) { |message| texts << message }

    swap_singleton(Geomash, :logger, -> { logger }) do
      [STATUS_XML, STATUS_XML_NO_CODE, EMPTY_SEARCH].each do |body|
        stub_geonames_search_body(body)
        begin
          Geomash::Geonames.geonames_id_from_geo_hash(NOWHERE.merge(country_part: 'Nowhereland'))
        rescue RuntimeError => e
          texts << e.message
        end
      end
    end

    refute_empty texts
    texts.each { |text| refute_includes text, 'test-user' }
  end

  # -- caching and timeouts ----------------------------------------------------------------

  def test_a_hierarchy_answer_is_cached
    stub = stub_request(:get, %r{\Ahttp://api\.geonames\.org/hierarchy})
           .to_return(status: 200, body: geonames_fixture('hierarchy_4984500.xml'))

    first = Geomash::Geonames.get_geonames_data('4984500')
    second = Geomash::Geonames.get_geonames_data('4984500')

    assert_equal first, second
    assert_requested stub, times: 1
  end

  def test_a_no_results_search_is_cached_too
    stub = stub_request(:get, %r{\Ahttp://api\.geonames\.org/search}).to_return(status: 200, body: EMPTY_SEARCH)
    geo_hash = NOWHERE.merge(city_part: nil, state_part: nil)

    2.times { Geomash::Geonames.geonames_id_from_geo_hash(geo_hash) }

    assert_requested stub, times: 1
  end

  def test_an_error_status_answer_is_never_cached
    stub = stub_request(:get, %r{\Ahttp://api\.geonames\.org/search}).to_return(status: 200, body: STATUS_XML)

    2.times { assert_raises(RuntimeError) { Geomash::Geonames.geonames_id_from_geo_hash(NOWHERE.dup) } }

    assert_requested stub, times: 2
  end

  def test_the_cache_key_does_not_depend_on_the_username
    stub = stub_request(:get, %r{\Ahttp://api\.geonames\.org/hierarchy})
           .to_return(status: 200, body: geonames_fixture('hierarchy_4984500.xml'))

    Geomash::Geonames.get_geonames_data('4984500')
    swap_singleton(Geomash::Geonames, :geonames_username, -> { 'another-user' }) do
      Geomash::Geonames.get_geonames_data('4984500')
    end

    assert_requested stub, times: 1
  end

  def test_a_username_in_the_params_is_not_part_of_the_cache_key
    stub = stub_request(:get, %r{\Ahttp://api\.geonames\.org/hierarchy})
           .to_return(status: 200, body: geonames_fixture('hierarchy_4984500.xml'))

    %w[first-user second-user].each do |name|
      Geomash::Geonames.send(:get, 'hierarchy', lang: 'en', geonameId: '4984500', username: name)
    end

    assert_requested stub, times: 1
  end

  def test_a_timeout_is_retried_and_then_reported_without_caching
    stub = stub_request(:get, %r{\Ahttp://api\.geonames\.org/hierarchy}).to_timeout
    sleeps = []

    result = swap_singleton(Geomash::Geonames, :sleep, ->(seconds) { sleeps << seconds }) do
      Geomash::Geonames.get_geonames_data('4984500')
    end

    assert_empty result
    assert_equal [60, 60], sleeps
    assert_requested stub, times: 3
  end

  def test_the_search_raises_a_generic_error_when_the_server_times_out
    stub_request(:get, %r{\Ahttp://api\.geonames\.org/search}).to_timeout

    error = swap_singleton(Geomash::Geonames, :sleep, ->(_seconds) {}) do
      assert_raises(RuntimeError) { Geomash::Geonames.geonames_id_from_geo_hash(NOWHERE.dup) }
    end

    assert_equal 'Geonames server appears to not be responding', error.message
  end
end
