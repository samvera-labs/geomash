# frozen_string_literal: true

require 'test_helper'
require 'uri'
require 'json'

# IdLookup against canned SPARQL answers. Every search the lookup sends is
# recorded in @queries (decoded) so the tests can inspect exactly what was asked.
class GettyIdLookupTest < ActiveSupport::TestCase
  IdLookup = Geomash::Getty::IdLookup

  SPARQL_URL = 'https://data.getty.edu/vocab/sparql'
  PREFERRED = '?place rdfs:label ?l .'
  ANY_LABEL = 'P1_is_identified_by'
  US = '7012149'
  US_STATE_TYPES = 'FILTER(?type IN (aat:300000776, aat:300387081))'
  OTHER_STATE_TYPES = 'FILTER(?type IN (aat:300000774, aat:300000772, aat:300235093, aat:300135982, ' \
                      'aat:300387176, aat:300387122, aat:300000776, aat:300236112, aat:300387506, ' \
                      'aat:300265612, aat:300387081))'
  COUNTRY_TYPE = 'FILTER(?type IN (aat:300128207))'
  CITY_TYPE = 'FILTER(?type IN (aat:300008347))'
  NEIGHBORHOOD_TYPE = 'FILTER(?type IN (aat:300000745))'
  NEIGHBORHOOD_OR_PLACE_TYPES = 'FILTER(?type IN (aat:300000745, aat:300008347))'

  def setup
    super
    Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new
    @queries = []
    @rules = []
    stub_request(:post, SPARQL_URL).to_return { |request| answer(request) }
  end

  def teardown
    Geomash.cache_store = nil
    super
  end

  # --- helpers --------------------------------------------------------

  # Answers any search whose text contains every needle with +id+ (nil: no match).
  # Rules are tried in order; a search matching no rule gets an empty answer.
  def on_search(*needles, id: nil)
    @rules << [needles, id]
  end

  def answer(request)
    query = URI.decode_www_form(request.body).to_h.fetch('query')
    @queries << query
    _, id = @rules.find { |needles, _| needles.all? { |needle| query.include?(needle) } }
    bindings = id ? [{ 'id' => { 'type' => 'literal', 'value' => id.to_s } }] : []
    { status: 200, body: JSON.generate('head' => { 'vars' => ['id'] }, 'results' => { 'bindings' => bindings }) }
  end

  def label(text)
    "= #{Geomash::Getty::Sparql.literal(text.downcase)})"
  end

  # The standardized term is the most specific part (one comma-free phrase), so the
  # Standardizer's own "original string differs" rules stay out of the way.
  def lookup(parts)
    term = parts.values_at(:neighborhood_part, :city_part, :state_part, :country_part).find(&:present?).to_s
    IdLookup.call({ standardized_term: term, original_term: term }.merge(parts))
  end

  def without_sleeping(&)
    swap_singleton(Kernel, :sleep, ->(*) {}, &)
  end

  def within_ids(query)
    query.scan(/^\s*\?place [^\n]*falls_within[^\n]* tgn:(\d+) \.$/).flatten
  end

  # The ids the lookup would find for a Massachusetts street address.
  def stub_boston_chain
    on_search(label('united states'), COUNTRY_TYPE, id: US)
    on_search(label('massachusetts'), id: '7007517')
    on_search(label('boston'), id: '7013445')
  end

  # --- country, state, city ------------------------------------------

  def test_country_only_returns_depth_1
    on_search(label('united states'), COUNTRY_TYPE, id: US)

    result = lookup(country_part: 'United States')

    assert_equal({ id: US, rdf: "https://data.getty.edu/vocab/tgn/#{US}", parse_depth: 1,
                   original_string_differs: false }, result)
    assert_equal 1, @queries.size
    assert_empty within_ids(@queries.first), 'the country search has nothing to be within'
  end

  def test_id_is_a_string_and_parse_depth_an_integer
    stub_boston_chain

    result = lookup(city_part: 'Boston', state_part: 'Massachusetts', country_part: 'United States')

    assert_kind_of String, result[:id]
    assert_equal '7013445', result[:id]
    assert_equal 3, result[:parse_depth]
  end

  def test_us_state_returns_depth_2
    on_search(label('united states'), COUNTRY_TYPE, id: US)
    on_search(label('massachusetts'), US_STATE_TYPES, id: '7007517')

    result = lookup(state_part: 'Massachusetts', country_part: 'United States')

    assert_equal '7007517', result[:id]
    assert_equal 2, result[:parse_depth]
    assert_equal false, result[:original_string_differs]
    assert_equal [US], within_ids(@queries.last)
  end

  def test_non_us_state_uses_the_listed_place_types_within_the_found_country
    on_search(label('canada'), COUNTRY_TYPE, id: '7005685')
    on_search(label('ontario'), OTHER_STATE_TYPES, id: '7002114')

    result = lookup(state_part: 'Ontario', country_part: 'Canada')

    assert_equal '7002114', result[:id]
    assert_equal 2, result[:parse_depth]
    assert_equal ['7005685'], within_ids(@queries.last)
  end

  # Walking every level below a whole country times out on Getty's side, so a state
  # is searched at most a few parent steps below its country.
  def test_state_searches_are_bounded_to_a_few_steps_below_the_country
    on_search(label('united states'), id: US)
    on_search(label('canada'), id: '7005685')

    lookup(state_part: 'Atlantis', country_part: 'United States')
    lookup(state_part: 'Atlantis', country_part: 'Canada')

    us_state, canada_state = @queries.select { |q| q.include?('"atlantis"') }.values_at(0, 2)

    assert_includes us_state, "?place crm:P89_falls_within tgn:#{US} ."
    assert_includes canada_state,
                    '?place (crm:P89_falls_within | crm:P89_falls_within/crm:P89_falls_within) tgn:7005685 .'
    assert(@queries.none? { |q| q.include?('P89_falls_within+') && q.include?('"atlantis"') })
  end

  # Pins the performance/coverage trade-off documented on IdLookup::US_STATE_DEPTH.
  def test_depth_caps_are_pinned_for_states_and_unbounded_below
    on_search(label('united states'), id: US)
    on_search(label('canada'), id: '7005685')
    on_search(label('massachusetts'), id: '7007517')
    on_search(label('ontario'), id: '7002114')
    on_search(label('boston'), id: '7013445')
    on_search(label('toronto'), id: '7013740')

    lookup(neighborhood_part: 'Nowhere', city_part: 'Boston', state_part: 'Massachusetts',
           country_part: 'United States')
    lookup(neighborhood_part: 'Nowhere', city_part: 'Toronto', state_part: 'Ontario', country_part: 'Canada')

    walk = ->(q) { q[/^\s*\?place (\S.*) tgn:\d+ \.$/, 1] }
    steps = ->(label_text) { @queries.select { |q| q.include?(label(label_text)) && walk.call(q) }.map(&walk).uniq }

    assert_equal ['crm:P89_falls_within'], steps.call('massachusetts'), 'US states: exactly one step'
    assert_equal ['(crm:P89_falls_within | crm:P89_falls_within/crm:P89_falls_within)'], steps.call('ontario'),
                 'other first-level divisions: one or two steps'
    assert_equal ['crm:P89_falls_within+'], steps.call('boston'), 'cities: unbounded'
    assert_equal ['crm:P89_falls_within+'], steps.call('toronto')
    assert_equal ['crm:P89_falls_within+'], steps.call('nowhere'), 'neighborhoods: unbounded'
  end

  def test_sparql_404_means_no_result_for_the_whole_lookup
    stub_request(:post, SPARQL_URL).to_return(status: 404)

    without_sleeping do
      assert_nil Geomash::TGN.tgn_id_from_geo_hash(city_part: 'Boston', state_part: 'Massachusetts',
                                                   country_part: 'United States')
    end
    assert_requested :post, SPARQL_URL, times: 1
  end

  def test_state_falls_back_to_any_label_when_the_preferred_label_misses
    on_search(label('austria'), COUNTRY_TYPE, ANY_LABEL, id: '7001001')
    on_search(label('vienna'), ANY_LABEL, id: '7003321')

    result = lookup(state_part: 'Vienna', country_part: 'Austria')

    assert_equal '7003321', result[:id]
    assert_equal 2, result[:parse_depth]
    kinds = @queries.map { |q| q.include?(ANY_LABEL) ? :any : :preferred }

    assert_equal %i[preferred any preferred any], kinds
  end

  def test_city_returns_depth_3_and_prefers_preferred_label
    on_search(label('united states'), COUNTRY_TYPE, id: US)
    on_search(label('massachusetts'), id: '7007517')
    on_search(label('newton'), PREFERRED, id: '2050214')
    on_search(label('newton'), ANY_LABEL, id: '2050444') # Newtown, which has an alternate name of Newton

    result = lookup(city_part: 'Newton', state_part: 'Massachusetts', country_part: 'United States')

    assert_equal '2050214', result[:id]
    assert_equal 3, result[:parse_depth]
    assert_equal 3, @queries.size, 'the any-label search is not needed when the preferred label matches'
    assert_equal CITY_TYPE, @queries.last[/FILTER\(\?type IN .*\)/]
    assert_equal ['7007517'], within_ids(@queries.last), 'the city is searched within the state'
  end

  def test_city_falls_back_to_any_label_when_no_preferred_label_matches
    stub_boston_chain
    @rules.pop # no "boston" answer for the preferred label
    on_search(label('boston'), ANY_LABEL, id: '7013445')

    result = lookup(city_part: 'Boston', state_part: 'Massachusetts', country_part: 'United States')

    assert_equal '7013445', result[:id]
    assert_includes @queries[-2], PREFERRED
    assert_includes @queries[-1], ANY_LABEL
    refute_includes @queries[-1], PREFERRED
  end

  def test_city_without_state_in_country_with_no_state_breakdown
    on_search(label('nihon'), COUNTRY_TYPE, id: '1000120')
    on_search(label('kyoto'), CITY_TYPE, id: '7001107')

    result = lookup(city_part: 'Kyoto', country_part: 'Japan')

    assert_equal '7001107', result[:id]
    assert_equal 3, result[:parse_depth]
    assert_equal ['1000120'], within_ids(@queries.last), 'with no state the city is searched within the country'
    assert_equal false, result[:original_string_differs]
  end

  def test_country_names_come_from_the_lookup_table_or_are_used_as_given
    on_search(label('viet nam'), id: '1000145')
    on_search(label('italy'), id: '1000080')

    assert_equal '1000145', lookup(country_part: 'Vietnam')[:id]
    assert_equal '1000080', lookup(country_part: 'Italy')[:id]
  end

  def test_blank_state_is_not_a_us_state_query
    stub_boston_chain

    lookup(city_part: 'Boston', country_part: 'United States')

    assert_equal ['7012149'], within_ids(@queries.last)
    assert_equal 2, @queries.size
  end

  # --- neighborhood ---------------------------------------------------

  def test_neighborhood_found_within_the_city
    stub_boston_chain
    on_search(label('roxbury'), NEIGHBORHOOD_TYPE, id: '7015002')

    result = lookup(neighborhood_part: 'Roxbury', city_part: 'Boston', state_part: 'Massachusetts',
                    country_part: 'United States')

    assert_equal '7015002', result[:id]
    assert_equal 4, result[:parse_depth]
    assert_equal ['7013445'], within_ids(@queries.last)
  end

  def test_neighborhood_second_try_without_city_restriction
    stub_boston_chain
    on_search(label('chestnut hill'), NEIGHBORHOOD_OR_PLACE_TYPES, PREFERRED, id: '7032056')

    result = lookup(neighborhood_part: 'Chestnut Hill', city_part: 'Boston', state_part: 'Massachusetts',
                    country_part: 'United States')

    assert_equal '7032056', result[:id]
    assert_equal 4, result[:parse_depth]
    second_try = @queries.last

    assert_equal ['7007517'], within_ids(second_try), 'second try is within the state only'
    refute_includes second_try, 'tgn:7013445'
    assert_includes second_try, PREFERRED
  end

  def test_unmatched_neighborhood_keeps_the_city_and_sets_original_string_differs
    stub_boston_chain

    result = lookup(neighborhood_part: 'Nowhereville', city_part: 'Boston', state_part: 'Massachusetts',
                    country_part: 'United States')

    assert_equal '7013445', result[:id]
    assert_equal 3, result[:parse_depth]
    assert_equal true, result[:original_string_differs]
  end

  def test_neighborhood_without_a_city_is_not_searched
    on_search(label('united states'), COUNTRY_TYPE, id: US)
    on_search(label('massachusetts'), id: '7007517')

    result = lookup(neighborhood_part: 'Roxbury', state_part: 'Massachusetts', country_part: 'United States')

    assert_equal 2, result[:parse_depth]
    assert_equal 2, @queries.size
  end

  # --- no match / differs ----------------------------------------------

  def test_unmatched_state_sets_original_string_differs
    on_search(label('united states'), COUNTRY_TYPE, id: US)

    result = lookup(city_part: 'Boston', state_part: 'Atlantis', country_part: 'United States')

    assert_equal US, result[:id]
    assert_equal 1, result[:parse_depth]
    assert_equal true, result[:original_string_differs]
    assert_equal 3, @queries.size, 'country, then the state by preferred and any label; no city search'
  end

  def test_unmatched_city_sets_original_string_differs
    on_search(label('united states'), COUNTRY_TYPE, id: US)
    on_search(label('massachusetts'), id: '7007517')

    result = lookup(city_part: 'Atlantis', state_part: 'Massachusetts', country_part: 'United States')

    assert_equal '7007517', result[:id]
    assert_equal 2, result[:parse_depth]
    assert_equal true, result[:original_string_differs]
  end

  def test_unmatched_country_returns_nil
    assert_nil lookup(country_part: 'Atlantis')
    assert_equal 2, @queries.size, 'preferred and any label'
  end

  def test_found_places_take_original_string_differs_from_the_standardizer
    stub_boston_chain

    plain = IdLookup.call(city_part: 'Boston', state_part: 'Massachusetts', country_part: 'United States',
                          standardized_term: 'Boston, Massachusetts', original_term: 'Boston, MA')
    with_street = IdLookup.call(city_part: 'Boston', state_part: 'Massachusetts', country_part: 'United States',
                                standardized_term: 'Boston, Massachusetts', original_term: 'Boston, MA',
                                street_part: '1 Main St')

    assert_equal false, plain[:original_string_differs]
    assert_equal true, with_street[:original_string_differs]
  end

  def test_ho_chi_minh_is_rewritten
    on_search(label('viet nam'), COUNTRY_TYPE, id: '1000145')
    on_search(label('hồ chí minh'), id: '7001069')

    result = lookup(state_part: 'Ho Chi Minh', country_part: 'Vietnam')

    assert_equal '7001069', result[:id]
    assert_equal 2, result[:parse_depth]
    refute_includes @queries.last, '"ho chi minh"'
  end

  def test_ids_in_an_answer_must_be_numeric
    on_search(label('united states'), id: 'not-an-id')

    assert_nil lookup(country_part: 'United States')
  end

  # Getty answers an any-label search with the Name node's text as +?id+ next to
  # the real (numeric) id.
  def test_rows_that_are_not_numeric_ids_are_skipped
    stub_request(:post, SPARQL_URL).to_return(
      status: 200,
      body: JSON.generate('results' => { 'bindings' => [
                            { 'id' => { 'type' => 'literal', 'value' => 'Thành Phố Hồ Chí Minh' } },
                            { 'id' => { 'type' => 'literal', 'datatype' => 'http://www.w3.org/2001/XMLSchema#integer',
                                        'value' => '7001063' } }
                          ] })
    )

    assert_equal '7001063', lookup(country_part: 'Vietnam')[:id]
  end

  def test_malformed_answers_mean_no_match
    [{}, { 'results' => 'x' }, { 'results' => { 'bindings' => 'x' } }, { 'results' => { 'bindings' => [nil, 5] } },
     { 'results' => { 'bindings' => [{ 'id' => 'x' }] } }].each do |body|
      stub_request(:post, SPARQL_URL).to_return(status: 200, body: JSON.generate(body))
      Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new

      assert_nil lookup(country_part: 'Vietnam'), body.inspect
    end
  end

  # --- text handling ---------------------------------------------------

  def test_label_with_quote_and_regex_characters_is_matched_literally
    on_search(label('united states'), id: US)
    on_search(label('illinois'), id: '7013000')
    on_search(label("o'fallon"), id: '2000001')
    on_search(label('st. (louis)'), id: '2000002')
    on_search(label('say "hi"'), id: '2000003')

    assert_equal '2000001', lookup(city_part: "O'Fallon", state_part: 'Illinois', country_part: 'United States')[:id]
    assert_equal '2000002', lookup(city_part: 'St. (Louis)', state_part: 'Illinois', country_part: 'United States')[:id]
    assert_equal '2000003', lookup(city_part: 'Say "Hi"', state_part: 'Illinois', country_part: 'United States')[:id]
    assert(@queries.any? { |q| q.include?(label("O'Fallon")) })
    assert(@queries.any? { |q| q.include?('= "st. (louis)")') })
    assert(@queries.any? { |q| q.include?('= "say \\"hi\\"")') })
    assert(@queries.none? { |q| q.include?('regex') })
  end

  def test_parts_are_stripped_before_use
    stub_boston_chain

    result = lookup(city_part: "  Boston\n", state_part: ' Massachusetts ', country_part: " United States\t")

    assert_equal '7013445', result[:id]
    assert_includes @queries.first, label('united states')
    assert_includes @queries[1], label('massachusetts')
    assert_includes @queries.last, label('boston')
  end

  def test_blank_parts_skip_levels_and_send_no_search
    on_search(label('united states'), id: US)
    on_search(label('massachusetts'), id: '7007517')

    result = lookup(city_part: ' ', state_part: 'Massachusetts', neighborhood_part: "\n", country_part: 'United States')

    assert_equal 2, result[:parse_depth]
    assert_equal 2, @queries.size
    assert(@queries.none? { |q| q.include?('= "")') }, 'a blank label would scan every place')

    @queries.clear

    assert_nil lookup(country_part: '   ')
    assert_nil lookup(country_part: nil)
    assert_nil lookup({})
    assert_empty @queries
  end

  def test_blank_state_with_a_blank_city_stops_at_the_country
    on_search(label('united states'), id: US)

    result = lookup(city_part: '', state_part: '', neighborhood_part: 'Roxbury', country_part: 'United States')

    assert_equal 1, result[:parse_depth]
    assert_equal 1, @queries.size
  end

  def test_input_that_is_not_a_hash_is_not_looked_up
    assert_nil IdLookup.call(nil)
    assert_nil IdLookup.call('Boston')
    assert_empty @queries
  end

  # --- every search is bounded ------------------------------------------

  def test_every_search_but_the_country_carries_a_within
    stub_boston_chain
    # The neighborhood misses, so both of its tries (and both label forms of the first) are sent.
    parts = { neighborhood_part: 'Nowhereville', city_part: 'Boston', state_part: 'Massachusetts',
              country_part: 'United States' }

    lookup(parts)

    country, *rest = @queries

    assert_empty within_ids(country)
    assert_operator rest.size, :>=, 4, 'state, city, neighborhood, neighborhood second try'
    rest.each { |q| assert_not_empty within_ids(q), "search without a within:\n#{q}" }
    assert_equal(1, @queries.count { |q| within_ids(q).empty? })
  end

  def test_every_fallback_search_also_carries_a_within
    on_search(label('united states'), id: US)
    on_search(label('massachusetts'), id: '7007517')
    parts = { neighborhood_part: 'Nowhereville', city_part: 'Nowhere', state_part: 'Massachusetts',
              country_part: 'United States' }

    lookup(parts)
    lookup(parts.except(:state_part))

    # The second lookup's country answer is cached, so one country search was sent.
    assert_equal 1, @queries.count { |q| within_ids(q).empty? }, 'only the country search is unbounded'
    @queries.reject { |q| q.include?(COUNTRY_TYPE) }.each { |q| assert_not_empty within_ids(q) }
  end

  def test_neighborhood_without_a_state_is_searched_within_the_city_then_the_country
    on_search(label('nihon'), id: '1000120')
    on_search(label('kyoto'), id: '7001107')

    lookup(neighborhood_part: 'Gion', city_part: 'Kyoto', country_part: 'Japan')

    gion = @queries.select { |q| q.include?('"gion"') }

    assert_equal([['7001107'], ['7001107'], ['1000120']], gion.map { |q| within_ids(q) })
  end

  # --- failures ----------------------------------------------------------

  def test_unavailable_returns_nil
    on_search(label('united states'), id: US)
    stub_request(:post, SPARQL_URL).to_return(status: 503)

    without_sleeping do
      assert_nil Geomash::TGN.tgn_id_from_geo_hash(country_part: 'United States', standardized_term: 'US')
      assert_raises(Geomash::Getty::UnavailableError) { IdLookup.call(country_part: 'United States') }
    end
  end

  def test_unavailable_deeper_down_returns_nil_not_a_partial_result
    on_search(label('united states'), id: US)
    @answered = 0
    # The country is answered, every later search fails.
    stub_request(:post, SPARQL_URL).to_return do |request|
      @answered += 1
      @answered == 1 ? answer(request) : { status: 503, body: '' }
    end

    without_sleeping do
      assert_nil Geomash::TGN.tgn_id_from_geo_hash(
        city_part: 'Boston', state_part: 'Massachusetts', country_part: 'United States',
        standardized_term: 'Boston, Massachusetts', original_term: 'Boston, MA'
      )
    end
  end

  def test_unavailable_is_logged_generically
    stub_request(:post, SPARQL_URL).to_return(status: 503)
    logged = []
    logger = Object.new
    logger.define_singleton_method(:warn) { |message| logged << message }

    without_sleeping do
      swap_singleton(Geomash, :logger, -> { logger }) do
        Geomash::TGN.tgn_id_from_geo_hash(city_part: 'Needle', country_part: 'United States')
      end
    end

    assert_includes logged.last, 'unavailable'
    logged.each { |message| assert_no_match(/needle|united states|select|sparql/i, message) }
  end

  def test_disabled_returns_nil_without_request
    WebMock.reset!
    config = ActiveSupport::HashWithIndifferentAccess.new(tgn_enabled: false)

    swap_singleton(Geomash, :config, -> { config }) do
      assert_nil Geomash::TGN.tgn_id_from_geo_hash(city_part: 'Boston', state_part: 'Massachusetts',
                                                   country_part: 'United States')
    end

    assert_not_requested :any, //
  end

  def test_facade_delegates_and_returns_the_lookup_hash
    on_search(label('united states'), id: US)

    result = Geomash::TGN.tgn_id_from_geo_hash(country_part: 'United States', standardized_term: 'United States',
                                               original_term: 'United States')

    assert_equal %i[id rdf parse_depth original_string_differs], result.keys
  end

  def test_facade_returns_nil_when_nothing_matches
    assert_nil Geomash::TGN.tgn_id_from_geo_hash(country_part: 'Atlantis')
  end
end
