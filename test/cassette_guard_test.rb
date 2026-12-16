# frozen_string_literal: true

require 'test_helper'

# with_getty_cassette must fail the test when a request finds no answer in the
# cassette, even though Getty's client and TGN turn VCR's refusal into nil.
class CassetteGuardTest < ActiveSupport::TestCase
  def setup
    super
    Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new
  end

  def teardown
    Geomash.cache_store = nil
    super
  end

  def lookup_hash
    { original_term: 'Nowhereville', standardized_term: 'Nowhereville', country_part: 'Nowhereville' }
  end

  def test_a_cassette_hit_passes_the_guard
    result = with_getty_cassette('tgn/2051159') { Geomash::TGN.get_tgn_data('2051159') }

    assert_not_nil result
    assert_empty GeomashTestHelpers.unhandled_requests
  end

  def test_a_place_request_the_cassette_lacks_fails_even_though_tgn_swallows_it
    returned = :unset
    error = assert_raises(Minitest::Assertion) do
      with_getty_cassette('guard/unrecorded') { returned = Geomash::TGN.get_tgn_data('7013445') }
    end

    assert_nil returned, 'TGN swallowed the refusal into nil, as the guard exists to expose'
    assert_includes error.message, 'guard/unrecorded'
    assert_includes error.message, 'GET https://data.getty.edu/vocab/tgn/7013445'
  end

  def test_a_sparql_request_the_cassette_lacks_fails_and_names_the_searched_label
    error = assert_raises(Minitest::Assertion) do
      with_getty_cassette('guard/unrecorded') { Geomash::TGN.tgn_id_from_geo_hash(lookup_hash) }
    end

    assert_includes error.message, 'POST https://data.getty.edu/vocab/sparql (label "nowhereville")'
  end

  def test_a_miss_is_reported_even_when_the_hit_part_of_the_block_works
    error = assert_raises(Minitest::Assertion) do
      with_getty_cassette('tgn/2051159') do
        Geomash::TGN.get_tgn_data('2051159')
        Geomash::TGN.get_tgn_data('7013445')
      end
    end

    assert_includes error.message, 'vocab/tgn/7013445'
    assert_not_includes error.message, 'vocab/tgn/2051159'
  end

  def test_misses_do_not_leak_into_the_next_cassette_block
    assert_raises(Minitest::Assertion) { with_getty_cassette('guard/unrecorded') { Geomash::TGN.get_tgn_data('1') } }

    assert_not_nil with_getty_cassette('tgn/2051159') { Geomash::TGN.get_tgn_data('2051159') }
  end

  def test_the_record_keeps_no_headers_or_credentials
    assert_raises(Minitest::Assertion) { with_getty_cassette('guard/unrecorded') { Geomash::TGN.get_tgn_data('1') } }
    # Only "METHOD URI (label)" lines are kept.
    GeomashTestHelpers.unhandled_requests.each { |line| assert_match(%r{\A(GET|POST) https://data\.getty\.edu/}, line) }
  end
end
