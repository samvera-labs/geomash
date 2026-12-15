# -*- coding: utf-8 -*-
# frozen_string_literal: true

require 'test_helper'

# Geomash.parse end to end, offline and deterministic:
#
# * The three Parser entry points are stubbed with the normalized hashes in
#   test/fixtures/parser_results.yml (what a real Parser run returns).
# * TGN lookups replay Getty's recorded answers (test/cassettes/geomash/<test>.yml,
#   one cassette per test; re-record with `rake getty:record TEST=test/geomash_test.rb`).
# * Geonames lookups replay recorded answers (test/cassettes/geonames/geomash/<test>.yml,
#   one cassette per test; re-record with `rake geonames:record TEST=test/geomash_test.rb`).
#
# The geocoder step is not exercised here (see parser_test.rb); what is checked
# is the pipeline: provider fall-through, the TGN retry with the entered names
# and the Geonames attachment.
#
# Several expectations below record what Geomash returns today, not what would
# be ideal. Each is marked where it occurs. The known gaps are:
#
# * Subjects about historical places are not handled, for example
#   "Jews--Soviet Union--History--Catalogs" or "Registers of births, etc.--Canada, Western".
# * "Synagogues--Germany--Baden-Württemberg--Directories": Google returns the
#   state as "Baden-Wurttemberg" (no umlaut), so it only matches TGN 7003692
#   through the retry with the names as entered.
# * Cities in countries with no state level (Tokyo), and cities whose state
#   name matches several TGN places (Sofia), resolve less deeply than they could.
#   See docs/superpowers/plans/follow-ups.md.

class GeomashTest < ActiveSupport::TestCase
  # Fixtures for the pipeline tests below.
  TERM = 'Boston, MA'
  BOSTON = {
    original_term: TERM, standardized_term: TERM, city_part: 'Boston',
    state_part: 'Massachusetts', country_part: 'United States'
  }.freeze
  TGN_HIT = { id: '7013445', rdf: 'https://data.getty.edu/vocab/tgn/7013445', parse_depth: 3,
              original_string_differs: false }.freeze
  GEONAMES_HIT = { id: '4930956', rdf: 'http://sws.geonames.org/4930956/about.rdf',
                   original_string_differs: false }.freeze

  GERMANY = { id: '7000084', rdf: 'https://data.getty.edu/vocab/tgn/7000084', parse_depth: 1,
              original_string_differs: true }.freeze
  BADEN = { id: '7003692', rdf: 'https://data.getty.edu/vocab/tgn/7003692', parse_depth: 2,
            original_string_differs: true }.freeze
  # The geocoder's spelling of the state loses the umlaut; the entered one has it.
  BADEN_TERM = 'Synagogues--Germany--Baden-Württemberg--Directories'
  BADEN_PARSED = {
    original_term: BADEN_TERM, standardized_term: 'Baden-Württemberg, Germany',
    state_part: 'Baden-Wurttemberg', country_part: 'Germany'
  }.freeze

  def setup
    super
    # A fresh cache per test, so the cassette holds every request the test needs
    # whatever order the tests run in (a query asked twice is asked once).
    Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new
  end

  def teardown
    Geomash.cache_store = nil
    super
  end

  # Geomash.parse with canned geocoder answers and Getty and Geonames replayed
  # from this test's cassettes.
  def parse(term, parse_term = false)
    cassette = "geomash/#{name.delete_prefix('test_')}"
    with_getty_cassette(cassette) do
      stub_parser_results(parser_results_fixture) do
        with_recorded_geonames(cassette) { Geomash.parse(term, parse_term) }
      end
    end
  end

  # Opens the Geonames cassette around each Geonames lookup only, so that while
  # recording, Getty requests go to the Getty cassette and Geonames requests to
  # the Geonames one. A lookup retried without its finest part calls itself;
  # that inner call stays inside the cassette already open.
  def with_recorded_geonames(cassette, &)
    original = Geomash::Geonames.method(:geonames_id_from_geo_hash)
    open = false
    lookup = lambda do |geo_hash|
      next original.call(geo_hash) if open

      open = true
      begin
        with_geonames_cassette(cassette) { original.call(geo_hash) }
      ensure
        open = false
      end
    end
    swap_singleton(Geomash::Geonames, :geonames_id_from_geo_hash, lookup, &)
  end

  def test_parse_with_flag
    result = parse('Cranberry industry--Massachusetts--History', true)
    assert_nil result[:city_part]
    assert_equal 'Massachusetts', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_nil result[:street_part]
    assert_equal '7007517', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '6254926', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('Massachusetts &gt; Hampden (county) &gt; Chicopee', true)
    assert_equal 'Chicopee', result[:city_part]
    assert_equal 'Massachusetts', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_nil result[:street_part]
    assert_equal '2049596', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '4933002', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('Massachusetts > Hampden (county) > Chicopee', true)
    assert_equal 'Chicopee', result[:city_part]
    assert_equal 'Massachusetts', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_nil result[:street_part]
    assert_equal '2049596', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '4933002', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    # Slight variation problem with neighborhood: 11. Bezirk (Vienna, Austria)--Biography
    result = parse('15. Bezirk (Rudolfsheim-Fünfhaus, Vienna, Austria)--Exhibitions', true)
    assert_equal 'Vienna', result[:city_part]
    assert_equal 'Vienna', result[:state_part]
    assert_equal 'Austria', result[:country_part]
    assert_equal 'Rudolfsheim-Fünfhaus', result[:neighborhood_part]
    assert_nil result[:street_part]
    assert_equal '7003321', result[:tgn][:id]
    assert_equal true, result[:tgn][:original_string_differs]
    assert_equal '2779138', result[:geonames][:id]
    assert_equal true, result[:geonames][:original_string_differs]

    result = parse('Synagogues--Germany--Baden-Württemberg--Directories', true)
    assert_nil result[:city_part]
    assert_equal 'Baden-Wurttemberg', result[:state_part] # assert_equal 'Baden-Wurttemberg', result[:state_part]
    assert_equal 'Germany', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_nil result[:street_part]
    assert_equal '7003692', result[:tgn][:id]
    assert_equal true, result[:tgn][:original_string_differs]
    assert_equal '2953481', result[:geonames][:id]
    assert_equal true, result[:geonames][:original_string_differs]

    # Known limitation: the best match is TGN 7009977 (the city). "Sofia" also
    # names two provinces; the first one found is taken as the state, and the
    # city is not under it, so only that province (7018763) resolves.
    result = parse('Naroden Etnografski Muzeĭ (Sofia, Bulgaria)--Catalogs', true)
    assert_equal 'Sofia', result[:city_part]
    assert_equal 'Sofia', result[:state_part]
    assert_equal 'Bulgaria', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_nil result[:street_part]
    assert_equal '7018763', result[:tgn][:id]
    assert_equal true, result[:tgn][:original_string_differs]
    assert_equal '727011', result[:geonames][:id]
    assert_equal true, result[:geonames][:original_string_differs]

    result = parse('Lettering--United States--History--19th century', true)
    assert_nil result[:city_part]
    assert_nil result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_nil result[:street_part]
    assert_equal '7012149', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '6252001', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('Abbeville (France)--History--20th century.', true)
    assert_equal 'Abbeville', result[:city_part]
    assert_equal 'Hauts-de-France', result[:state_part]
    assert_equal 'France', result[:country_part]
    assert_nil result[:street_part]
    assert_equal '7010587', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '3038789', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]
  end

  def test_parse_with_no_flag
    result = parse('Boston, MA')
    assert_equal 'Boston', result[:city_part]
    assert_equal 'Massachusetts', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_nil result[:street_part]
    assert_equal '7013445', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '4930956', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('New York, NY')
    assert_equal 'New York', result[:city_part]
    assert_equal 'New York', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_nil result[:street_part]
    assert_equal '7007567', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '5128581', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('Washington, DC')
    assert_equal 'Washington', result[:city_part]
    assert_equal 'District of Columbia', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_nil result[:street_part]
    assert_equal '7013962', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '4140963', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('Roxbury (Boston, Mass.)')
    assert_equal 'Boston', result[:city_part]
    assert_equal 'Massachusetts', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_equal 'Roxbury', result[:neighborhood_part]
    assert_nil result[:street_part]
    assert_equal '7015002', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '4949151', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('Roxbury, Mass.')
    assert_equal 'Boston', result[:city_part]
    assert_equal 'Massachusetts', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_equal 'Roxbury', result[:neighborhood_part]
    assert_nil result[:street_part]
    assert_equal '7015002', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '4949151', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('Vietnam')
    assert_nil result[:city_part]
    assert_nil result[:state_part]
    assert_equal 'Vietnam', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_equal '1000145', result[:tgn][:id]
    assert_nil result[:street_part]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '1562822', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('Soviet Union')
    assert_nil result[:city_part]
    assert_nil result[:state_part]
    assert_nil result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_nil result[:tgn]
    assert_nil result[:street_part]

    result = parse('Fenway (Boston, Mass.)')
    assert_equal 'Boston', result[:city_part]
    assert_equal 'Massachusetts', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_equal '7013445', result[:tgn][:id]
    assert_nil result[:street_part]
    assert_equal true, result[:tgn][:original_string_differs]
    assert_equal '4930956', result[:geonames][:id]
    assert_equal true, result[:geonames][:original_string_differs]

    # Known limitation, a country with no state level: the best matches are
    # TGN 7004472 and Geonames 1850147, but TGN only resolves the country, and
    # the Geonames result is still flagged as differing from the original string.
    result = parse('Tokyo, Japan')
    assert_nil result[:city_part]
    assert_equal 'Tokyo', result[:state_part]
    assert_equal 'Japan', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_equal '1000120', result[:tgn][:id]
    assert_equal true, result[:tgn][:original_string_differs]
    assert_equal '1850147', result[:geonames][:id]
    assert_equal true, result[:geonames][:original_string_differs]

    result = parse('Atlanta, MI')
    assert_equal 'Atlanta', result[:city_part]
    assert_equal 'Michigan', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_equal '2051159', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '4984500', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    # Known limitation: "Korea" could mean either country. Google answers with
    # South Korea, so that is what is parsed.
    result = parse('Korea')
    assert_nil result[:city_part]
    assert_nil result[:state_part]
    assert_equal 'South Korea', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_equal '7000299', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '1835841', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('Northern Ireland')
    assert_nil result[:city_part]
    assert_equal 'Northern Ireland', result[:state_part]
    assert_equal 'United Kingdom', result[:country_part]
    assert_nil result[:neighborhood_part]
    assert_equal '7002448', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '2641364', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    result = parse('Phnom Penh (Cambodia)')
    assert_equal '7004076', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '1821306', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    # Known limitation: the best TGN match is 1000145 (the city), but only Vietnam resolves.
    result = parse('Ho Chi Minh City (Vietnam)')
    assert_equal '7001069', result[:tgn][:id]
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '1566083', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]

    # "Newton" must win over "Newtown", which has "Newton" as an alternate name.
    # Open question: should the neighborhood Chestnut Hill resolve as well?
    result = parse('Chestnut Hill, Massachusetts')
    assert_equal 'Newton', result[:city_part]
    assert_equal 'Massachusetts', result[:state_part]
    assert_equal 'United States', result[:country_part]
    assert_equal 'Chestnut Hill', result[:neighborhood_part]
    assert_equal '7032056', result[:tgn][:id] #2050214 or
    assert_equal false, result[:tgn][:original_string_differs]
    assert_equal '4932957', result[:geonames][:id]
    assert_equal false, result[:geonames][:original_string_differs]
  end

  # -- Pipeline behaviour -------------------------------------------------------
  #
  # TGN and Geonames are replaced by fakes here, so these tests need neither a
  # cassette nor a stub; any real request would be refused.

  # Runs the block with fake lookups (each a callable taking the geo hash).
  def with_lookups(tgn: ->(_hash) { TGN_HIT.dup }, geonames: ->(_hash) { GEONAMES_HIT.dup }, &)
    swap_singleton(Geomash::TGN, :tgn_id_from_geo_hash, tgn) do
      swap_singleton(Geomash::Geonames, :geonames_id_from_geo_hash, geonames, &)
    end
  end

  def refuse(name)
    ->(_hash) { flunk "#{name} must not be asked" }
  end

  def test_first_provider_with_a_result_wins_and_later_ones_are_not_asked
    with_lookups do
      stub_parser_providers(mapquest: { TERM => BOSTON }, bing: { TERM => { city_part: 'Bing' } },
                            google: { TERM => { city_part: 'Google' } }) do |calls|
        result = Geomash.parse(TERM)

        assert_equal 'Boston', result[:city_part]
        assert_equal [[:mapquest, TERM, false]], calls
      end
    end
  end

  def test_blank_mapquest_falls_through_to_bing_and_not_to_google
    with_lookups do
      stub_parser_providers(bing: { TERM => BOSTON }, google: { TERM => { city_part: 'Google' } }) do |calls|
        result = Geomash.parse(TERM)

        assert_equal 'Boston', result[:city_part]
        assert_equal [[:mapquest, TERM, false], [:bing, TERM, false]], calls
      end
    end
  end

  def test_blank_mapquest_and_bing_fall_through_to_google
    with_lookups do
      stub_parser_providers(google: { TERM => BOSTON }) do |calls|
        result = Geomash.parse(TERM)

        assert_equal 'Boston', result[:city_part]
        assert_equal [[:mapquest, TERM, false], [:bing, TERM, false], [:google, TERM, false]], calls
      end
    end
  end

  def test_every_provider_blank_gives_an_empty_result_and_no_lookups
    with_lookups(tgn: refuse('TGN'), geonames: refuse('Geonames')) do
      stub_parser_providers do |calls|
        assert_equal({}, Geomash.parse(TERM))
        assert_equal %i[mapquest bing google], calls.map(&:first)
      end
    end
  end

  def test_blank_term_asks_nobody
    with_lookups(tgn: refuse('TGN'), geonames: refuse('Geonames')) do
      stub_parser_providers(mapquest: { '' => BOSTON }) do |calls|
        [nil, '', '   '].each { |term| assert_equal({}, Geomash.parse(term)) }
        assert_empty calls
      end
    end
  end

  def test_parse_term_flag_is_forwarded_to_every_provider_asked
    with_lookups do
      stub_parser_providers(google: { TERM => BOSTON }) do |calls|
        Geomash.parse(TERM, true)

        assert_equal [[:mapquest, TERM, true], [:bing, TERM, true], [:google, TERM, true]], calls
      end
    end
  end

  # -- Pipeline: TGN and Geonames attachment ------------------------------------

  def test_tgn_and_geonames_matches_are_attached_to_the_parsed_hash
    seen = []
    tgn = lambda do |hash|
      seen << [:tgn, hash[:city_part], hash[:state_part], hash[:country_part]]
      TGN_HIT.dup
    end
    geonames = lambda do |hash|
      seen << [:geonames, hash[:tgn]&.fetch(:id)]
      GEONAMES_HIT.dup
    end
    with_lookups(tgn: tgn, geonames: geonames) do
      stub_parser_results(TERM => BOSTON) do
        result = Geomash.parse(TERM)

        assert_equal TGN_HIT, result[:tgn]
        assert_equal GEONAMES_HIT, result[:geonames]
        assert_equal 'Boston', result[:city_part]
      end
    end
    # Geonames is asked after TGN, with the TGN match already on the hash.
    assert_equal [[:tgn, 'Boston', 'Massachusetts', 'United States'], [:geonames, '7013445']], seen
  end

  def test_a_result_without_a_country_gets_no_tgn_or_geonames
    with_lookups(tgn: refuse('TGN'), geonames: refuse('Geonames')) do
      stub_parser_results(TERM => BOSTON.except(:country_part)) do
        result = Geomash.parse(TERM)

        assert_equal 'Boston', result[:city_part]
        assert_not result.key?(:tgn)
        assert_not result.key?(:geonames)
      end
    end
  end

  def test_geonames_without_a_match_leaves_nil_and_keeps_the_tgn_match
    with_lookups(geonames: ->(_hash) {}) do
      stub_parser_results(TERM => BOSTON) do
        result = Geomash.parse(TERM)

        assert_equal '7013445', result[:tgn][:id]
        assert result.key?(:geonames)
        assert_nil result[:geonames]
      end
    end
  end

  # -- Pipeline: TGN retry with the entered names -------------------------------

  # A TGN fake answering by the state it is asked for; records the states asked.
  def tgn_by_state(answers, asked)
    lambda do |hash|
      asked << hash[:state_part]
      answers[hash[:state_part]]&.dup
    end
  end

  def test_a_shallow_mismatch_is_retried_with_the_entered_names_and_a_deeper_match_wins
    asked = []
    answers = { 'Baden-Wurttemberg' => GERMANY, 'Baden-Württemberg' => BADEN }
    with_lookups(tgn: tgn_by_state(answers, asked)) do
      stub_parser_results(BADEN_TERM => BADEN_PARSED) do
        result = Geomash.parse(BADEN_TERM, true)

        assert_equal BADEN, result[:tgn]
        # The parsed hash itself keeps the geocoder's spelling.
        assert_equal 'Baden-Wurttemberg', result[:state_part]
      end
    end
    assert_equal %w[Baden-Wurttemberg Baden-Württemberg], asked
  end

  def test_the_retry_does_not_replace_a_match_that_is_not_deeper
    asked = []
    answers = { 'Baden-Wurttemberg' => BADEN, 'Baden-Württemberg' => BADEN.merge(id: '1') }
    with_lookups(tgn: tgn_by_state(answers, asked)) do
      stub_parser_results(BADEN_TERM => BADEN_PARSED) do
        assert_equal '7003692', Geomash.parse(BADEN_TERM, true)[:tgn][:id]
      end
    end
    assert_equal %w[Baden-Wurttemberg Baden-Württemberg], asked
  end

  def test_the_retry_does_not_replace_a_match_with_a_shallower_one
    asked = []
    answers = { 'Baden-Wurttemberg' => BADEN, 'Baden-Württemberg' => GERMANY }
    with_lookups(tgn: tgn_by_state(answers, asked)) do
      stub_parser_results(BADEN_TERM => BADEN_PARSED) do
        assert_equal BADEN, Geomash.parse(BADEN_TERM, true)[:tgn]
      end
    end
    assert_equal %w[Baden-Wurttemberg Baden-Württemberg], asked
  end

  def test_a_retry_that_finds_nothing_keeps_the_first_match
    asked = []
    with_lookups(tgn: tgn_by_state({ 'Baden-Wurttemberg' => BADEN }, asked)) do
      stub_parser_results(BADEN_TERM => BADEN_PARSED) do
        result = Geomash.parse(BADEN_TERM, true)

        assert_equal BADEN, result[:tgn]
        assert_equal GEONAMES_HIT, result[:geonames]
      end
    end
    assert_equal %w[Baden-Wurttemberg Baden-Württemberg], asked
  end

  def test_the_retry_supplies_a_match_when_the_first_lookup_found_nothing
    asked = []
    answers = { 'Baden-Württemberg' => BADEN }
    with_lookups(tgn: tgn_by_state(answers, asked)) do
      stub_parser_results(BADEN_TERM => BADEN_PARSED) do
        assert_equal BADEN, Geomash.parse(BADEN_TERM, true)[:tgn]
      end
    end
    assert_equal %w[Baden-Wurttemberg Baden-Württemberg], asked
  end

  def test_no_retry_when_the_match_is_exact
    asked = []
    with_lookups(tgn: tgn_by_state({ 'Massachusetts' => TGN_HIT }, asked)) do
      stub_parser_results(TERM => BOSTON) do
        assert_equal TGN_HIT, Geomash.parse(TERM)[:tgn]
      end
    end
    assert_equal ['Massachusetts'], asked
  end

  def test_no_retry_when_the_match_differs_but_the_result_has_no_state
    asked = []
    country_only = { id: '7000084', parse_depth: 1, original_string_differs: true }
    with_lookups(tgn: tgn_by_state({ nil => country_only }, asked)) do
      stub_parser_results('Germany' => { original_term: 'Germany', standardized_term: 'Germany',
                                         country_part: 'Germany' }) do
        assert_equal country_only, Geomash.parse('Germany')[:tgn]
      end
    end
    assert_equal [nil], asked
  end
end
