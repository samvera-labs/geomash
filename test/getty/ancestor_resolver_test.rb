# frozen_string_literal: true

require 'test_helper'
require 'json'
require 'logger'
require 'stringio'

class GettyAncestorResolverTest < ActiveSupport::TestCase
  include GettyDocs

  Resolver = Geomash::Getty::AncestorResolver
  Ancestor = Geomash::Getty::Ancestor

  COUNTY = '300000771'
  STATE = '300000776'
  AREA = '300387064'
  COUNTRY = '300128207'
  CONTINENT = '300128176'
  CITY = '300008347'
  CITY_ALT = '300008389'
  HIERARCHY_ROOT = '300387516'

  def setup
    super
    Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new
  end

  def teardown
    Geomash.cache_store = nil
    super
  end

  # The place whose ancestors are wanted: Cape Canaveral, in Brevard (1002200).
  def cape
    place_for(id: '7013534', label: 'Canaveral, Cape', types: [%w[300008850 capes]], parent: '1002200')
  end

  def assert_sparql_requested(times)
    assert_requested :post, SPARQL_URL, times: times
  end

  def without_sleeping(&)
    swap_singleton(Kernel, :sleep, ->(*) {}, &)
  end

  # Collects warn messages in place of Geomash.logger.
  class CapturedLog
    attr_reader :messages

    def initialize
      @messages = []
    end

    def warn(message)
      @messages << message
    end
  end

  def capture_log(&)
    log = CapturedLog.new
    swap_singleton(Geomash, :logger, -> { log }, &)
    log.messages
  end

  # -- primary path -----------------------------------------------------------

  def test_returns_no_ancestors_and_makes_no_request_without_a_parent
    place = place_for(id: '1000000', label: 'Top', types: [[HIERARCHY_ROOT, 'hierarchy roots']])

    assert_equal [], Resolver.call(place)
    assert_not_requested :any, //
  end

  def test_returns_sparql_rows_as_ancestors_nearest_first_in_one_request
    # Rows arrive in arbitrary order.
    stub_ancestors(ancestor_row('7012149', 'United States', COUNTRY, '1000001'),
                   ancestor_row('1000001', 'North and Central America', CONTINENT),
                   ancestor_row('7007240', 'Florida', STATE, '7012149'),
                   ancestor_row('1002200', 'Brevard', COUNTY, '7007240'))

    result = Resolver.call(cape)

    assert_equal [Ancestor.new(id: '1002200', label: 'Brevard', place_type_id: COUNTY),
                  Ancestor.new(id: '7007240', label: 'Florida', place_type_id: STATE),
                  Ancestor.new(id: '7012149', label: 'United States', place_type_id: COUNTRY),
                  Ancestor.new(id: '1000001', label: 'North and Central America', place_type_id: CONTINENT)],
                 result
    assert_sparql_requested 1
    assert_not_requested :get, %r{data\.getty\.edu/vocab/tgn}
  end

  def test_queries_for_the_place_id_only
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY))

    Resolver.call(cape)

    assert_requested(:post, SPARQL_URL) do |request|
      URI.decode_www_form(request.body).to_h['query'].include?('tgn:7013534 crm:P89_falls_within+')
    end
  end

  def test_a_node_with_two_parents_follows_its_own_documents_preferred_parent
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'),
                   ancestor_row('7007240', 'Florida', STATE, '7012149'),
                   ancestor_row('7012149', 'United States', COUNTRY, '1000001'),
                   ancestor_row('7012149', 'United States', COUNTRY, '8725217'),
                   ancestor_row('1000001', 'North and Central America', CONTINENT, '1000000'),
                   ancestor_row('8725217', 'NAFTA', '300387506', '1000000'),
                   ancestor_row('1000000', 'Top of the TGN hierarchy', HIERARCHY_ROOT))
    us_doc = stub_place_doc('7012149', place_doc(id: '7012149', label: 'United States',
                                                 types: [[COUNTRY, 'nations']], parent: '1000001',
                                                 other_parents: ['8725217']))

    result = Resolver.call(cape)

    assert_equal %w[1002200 7007240 7012149 1000001], result.map(&:id)
    refute_includes result.map(&:label), 'NAFTA'
    assert_requested us_doc, times: 1
    assert_place_not_requested('8725217')
  end

  def test_two_place_types_with_different_keys_use_the_documents_preferred_type
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'),
                   ancestor_row('7007240', 'Florida', STATE),
                   ancestor_row('7007240', 'Florida', AREA))
    florida = stub_place_doc('7007240', place_doc(id: '7007240', label: 'Florida',
                                                  types: [[AREA, 'areas'], [STATE, 'states']],
                                                  preferred: STATE))

    result = Resolver.call(cape)

    assert_equal [COUNTY, STATE], result.map(&:place_type_id)
    assert_requested florida, times: 1
  end

  def test_the_documents_preferred_type_wins_even_when_it_is_the_area
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'),
                   ancestor_row('7007240', 'Florida', STATE),
                   ancestor_row('7007240', 'Florida', AREA))
    stub_place_doc('7007240', place_doc(id: '7007240', label: 'Florida', types: [[STATE, 's'], [AREA, 'a']],
                                        preferred: AREA))

    assert_equal [COUNTY, AREA], Resolver.call(cape).map(&:place_type_id)
  end

  def test_duplicate_types_with_the_same_key_need_no_extra_request
    stub_ancestors(ancestor_row('1002200', 'Brevard', CITY, '7007240'),
                   ancestor_row('1002200', 'Brevard', CITY_ALT, '7007240'),
                   ancestor_row('7007240', 'Florida', STATE))

    result = Resolver.call(cape)

    assert_equal %w[1002200 7007240], result.map(&:id)
    assert_equal CITY, result.first.place_type_id
    assert_not_requested :get, %r{data\.getty\.edu/vocab/tgn}
  end

  # A mapped type next to an unmapped one is not ambiguous: the mapped type is
  # taken without reading the document.
  def test_a_mapped_type_next_to_an_unmapped_one_needs_no_document
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'),
                   ancestor_row('1002200', 'Brevard', '300000000', '7007240'),
                   ancestor_row('7007240', 'Florida', '300387105'),
                   ancestor_row('7007240', 'Florida', STATE))

    assert_equal [COUNTY, STATE], Resolver.call(cape).map(&:place_type_id)
    assert_not_requested :get, %r{data\.getty\.edu/vocab/tgn}
  end

  def test_the_world_facet_ends_the_chain_and_is_not_returned
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'),
                   ancestor_row('7007240', 'Florida', STATE, '7029392'),
                   ancestor_row('7029392', 'World', '300387575', '1000000'),
                   ancestor_row('7029392', 'World', '300386699', '1000000'),
                   ancestor_row('1000000', 'Top of the TGN hierarchy', HIERARCHY_ROOT))

    assert_equal %w[1002200 7007240], Resolver.call(cape).map(&:id)
    assert_not_requested :get, %r{data\.getty\.edu/vocab/tgn}
  end

  def test_the_hierarchy_root_ends_the_chain_and_is_not_returned
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '1000000'),
                   ancestor_row('1000000', 'Top of the TGN hierarchy', HIERARCHY_ROOT, '1000002'),
                   ancestor_row('1000002', 'Beyond', STATE))

    assert_equal %w[1002200], Resolver.call(cape).map(&:id)
  end

  def test_a_node_whose_types_are_all_unmapped_uses_its_first_type
    stub_ancestors(ancestor_row('1002200', 'Brevard', '300000000', '7007240'),
                   ancestor_row('1002200', 'Brevard', '300000001', '7007240'),
                   ancestor_row('7007240', 'Florida', STATE))

    assert_equal ['300000000', STATE], Resolver.call(cape).map(&:place_type_id)
    assert_not_requested :get, %r{data\.getty\.edu/vocab/tgn}
  end

  def test_the_district_of_columbia_label_decides_the_mapped_key
    place = place_for(id: '1', label: 'Washington', types: [[CITY, 'cities']], parent: '7013445')
    stub_ancestors(ancestor_row('7013445', 'District of Columbia', '300387081', '7012149'),
                   ancestor_row('7013445', 'District of Columbia', STATE, '7012149'),
                   ancestor_row('7012149', 'United States', COUNTRY))
    # Both types map to :state for this label, so no document is needed.
    assert_equal %w[7013445 7012149], Resolver.call(place).map(&:id)
    assert_not_requested :get, %r{data\.getty\.edu/vocab/tgn}
  end

  def test_a_parent_getty_has_no_document_for_ends_the_chain
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'))
    stub_request(:get, place_url('7007240')).to_return(status: 404)

    assert_equal %w[1002200], Resolver.call(cape).map(&:id)
    assert_place_requested('7007240')
  end

  def test_a_mid_chain_parent_without_a_row_is_read_from_its_document
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'),
                   ancestor_row('7012149', 'United States', COUNTRY, '1000001'),
                   ancestor_row('1000001', 'North and Central America', CONTINENT))
    florida = stub_place_doc('7007240', place_doc(id: '7007240', label: 'Florida', types: [[STATE, 'states']],
                                                  parent: '7012149'))

    result = Resolver.call(cape)

    assert_equal [Ancestor.new(id: '1002200', label: 'Brevard', place_type_id: COUNTY),
                  Ancestor.new(id: '7007240', label: 'Florida', place_type_id: STATE),
                  Ancestor.new(id: '7012149', label: 'United States', place_type_id: COUNTRY),
                  Ancestor.new(id: '1000001', label: 'North and Central America', place_type_id: CONTINENT)],
                 result
    assert_sparql_requested 1
    assert_requested florida, times: 1
  end

  def test_a_missing_row_never_returns_a_shorter_chain_when_the_document_is_unavailable
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'))
    stub_request(:get, place_url('7007240')).to_return(status: 503)

    assert_raises(Geomash::Getty::UnavailableError) { without_sleeping { Resolver.call(cape) } }
  end

  def test_an_answer_one_row_short_of_the_limit_is_used_as_it_is
    filler = (1..(Geomash::Getty::Sparql::ANCESTOR_ROW_LIMIT - 3)).map { |n| ancestor_row((5000 + n).to_s, 'X', STATE) }
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'),
                   ancestor_row('7007240', 'Florida', STATE), *filler)

    assert_equal %w[1002200 7007240], Resolver.call(cape).map(&:id)
    assert_not_requested :get, %r{data\.getty\.edu/vocab/tgn}
  end

  # An answer as long as the row limit may have been cut short.
  def test_an_answer_at_the_row_limit_is_not_trusted_and_the_walk_is_used
    filler = (1..(Geomash::Getty::Sparql::ANCESTOR_ROW_LIMIT - 1)).map { |n| ancestor_row((5000 + n).to_s, 'X', STATE) }
    stub_ancestors(ancestor_row('1002200', 'Wrong', COUNTY, '7007240'),
                   ancestor_row('7007240', 'Wrong', STATE), *filler)
    brevard = stub_place_doc('1002200', place_doc(id: '1002200', label: 'Brevard', types: [[COUNTY, 'c']],
                                                  parent: '7007240'))
    florida = stub_place_doc('7007240', place_doc(id: '7007240', label: 'Florida', types: [[STATE, 's']]))

    result = Resolver.call(cape)

    assert_equal %w[Brevard Florida], result.map(&:label)
    assert_sparql_requested 1
    assert_requested brevard, times: 1
    assert_requested florida, times: 1
  end

  # -- labels -------------------------------------------------------------------

  def test_label_prefers_english_then_untagged_then_pinyin_then_first
    stub_ancestors(ancestor_row('1002200', 'Bravard', COUNTY, '7007240', lang: 'fr'),
                   ancestor_row('1002200', 'Brevard', COUNTY, '7007240', lang: 'en'),
                   ancestor_row('1002200', 'Brevard plain', COUNTY, '7007240'),
                   ancestor_row('7007240', 'Floride', STATE, '7012149', lang: 'fr'),
                   ancestor_row('7007240', 'Florida', STATE, '7012149'),
                   ancestor_row('7012149', 'Etats-Unis', COUNTRY, nil, lang: 'fr'),
                   ancestor_row('7012149', 'Meiguo', COUNTRY, nil, lang: 'zh-latn-pinyin'))

    assert_equal %w[Brevard Florida Meiguo], Resolver.call(cape).map(&:label)
  end

  # Getty's rdfs:label is the place's own-language name (Italia, Zhongguo); the
  # English preferred name arrives in its own column.
  def test_the_preferred_english_name_beats_the_default_label
    stub_ancestors(ancestor_row('1002200', 'Brevardo', COUNTY, '7007240', label_en: 'Brevard'),
                   ancestor_row('1002200', 'Brevardo', COUNTY, '7007240'),
                   ancestor_row('7007240', 'Florida', STATE, '7012149', lang: 'en'),
                   ancestor_row('7012149', 'Etats-Unis', COUNTRY, nil, label_en: 'United States'),
                   ancestor_row('7012149', 'Etats-Unis', COUNTRY, nil, label_en: 'USA'))

    assert_equal ['Brevard', 'Florida', 'United States'], Resolver.call(cape).map(&:label)
  end

  def test_a_blank_english_name_is_ignored
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, nil, label_en: ' '),
                   ancestor_row('1002200', 'Brevard', COUNTY, nil, label_en: '-'))

    assert_equal ['Brevard'], Resolver.call(cape).map(&:label)
  end

  def test_label_falls_back_to_the_first_when_nothing_preferred_exists
    stub_ancestors(ancestor_row('1002200', 'Premier', COUNTY, nil, lang: 'fr'),
                   ancestor_row('1002200', 'Second', COUNTY, nil, lang: 'de'))

    assert_equal ['Premier'], Resolver.call(cape).map(&:label)
  end

  def test_blank_and_dash_labels_are_not_used
    stub_ancestors(ancestor_row('1002200', '-', COUNTY, nil, lang: 'en'),
                   ancestor_row('1002200', '  ', COUNTY),
                   ancestor_row('1002200', 'Brevard', COUNTY, nil, lang: 'fr'))

    assert_equal ['Brevard'], Resolver.call(cape).map(&:label)
  end

  def test_missing_row_label_comes_from_the_ancestors_document
    stub_ancestors(ancestor_row('1002200', nil, COUNTY))
    document = stub_place_doc('1002200', place_doc(id: '1002200', label: 'Brevard', types: [[COUNTY, 'counties']]))

    assert_equal ['Brevard'], Resolver.call(cape).map(&:label)
    assert_requested document, times: 1
  end

  def test_an_ancestor_without_any_label_is_skipped_with_a_generic_warning
    stub_ancestors(ancestor_row('1002200', nil, COUNTY, '7007240'),
                   ancestor_row('7007240', 'Florida', STATE))
    stub_place_doc('1002200', place_doc(id: '1002200', types: [[COUNTY, 'counties']]))

    result = nil
    warnings = capture_log { result = Resolver.call(cape) }

    assert_equal %w[7007240], result.map(&:id)
    assert_equal ['Getty ancestor skipped: no label'], warnings
  end

  # -- limits and cycles -----------------------------------------------------------

  def chain_rows(length)
    (1..length).map { |n| ancestor_row((2000 + n).to_s, "Place #{n}", STATE, n == length ? nil : (2001 + n).to_s) }
  end

  def test_depth_is_capped_on_the_sparql_path
    stub_ancestors(*chain_rows(30))
    place = place_for(id: '1', label: 'Start', types: [[CITY, 'c']], parent: '2001')

    result = Resolver.call(place)

    assert_equal Resolver::MAX_DEPTH, result.length
    assert_equal 12, Resolver::MAX_DEPTH
    assert_equal '2001', result.first.id
  end

  def test_a_cycle_on_the_sparql_path_is_visited_once
    stub_ancestors(ancestor_row('2001', 'A', STATE, '2002'), ancestor_row('2002', 'B', COUNTRY, '2001'))
    place = place_for(id: '1', label: 'Start', types: [[CITY, 'c']], parent: '2001')

    assert_equal %w[2001 2002], Resolver.call(place).map(&:id)
  end

  def test_a_chain_leading_back_to_the_place_itself_stops
    stub_ancestors(ancestor_row('2001', 'A', STATE, '1'), ancestor_row('1', 'Start', CITY, '2001'))
    place = place_for(id: '1', label: 'Start', types: [[CITY, 'c']], parent: '2001')

    assert_equal %w[2001], Resolver.call(place).map(&:id)
  end

  # -- fallback: walking part_of ----------------------------------------------------------

  def stub_walk_chain(length)
    (1..length).each do |n|
      parent = n == length ? nil : (2001 + n).to_s
      stub_place_doc(format('%d', 2000 + n), place_doc(id: (2000 + n).to_s, label: "Place #{n}",
                                                       types: [[STATE, 's']], parent: parent))
    end
  end

  def test_walks_part_of_when_sparql_is_unavailable
    stub_request(:post, SPARQL_URL).to_return(status: 503)
    brevard = stub_place_doc('1002200', place_doc(id: '1002200', label: 'Brevard', types: [[COUNTY, 'counties']],
                                                  parent: '7007240'))
    florida = stub_place_doc('7007240', place_doc(id: '7007240', label: 'Florida', types: [[STATE, 'states']]))

    result = without_sleeping { Resolver.call(cape) }

    assert_equal [Ancestor.new(id: '1002200', label: 'Brevard', place_type_id: COUNTY),
                  Ancestor.new(id: '7007240', label: 'Florida', place_type_id: STATE)], result
    assert_sparql_requested Geomash::Getty::Client::MAX_ATTEMPTS
    assert_requested brevard, times: 1
    assert_requested florida, times: 1
  end

  def test_walks_part_of_when_sparql_answers_with_a_redirect
    stub_request(:post, SPARQL_URL)
      .to_return(status: 302, headers: { 'Location' => 'https://data.getty.edu/vocab/sparql2' })
    stub_place_doc('1002200', place_doc(id: '1002200', label: 'Brevard', types: [[COUNTY, 'counties']],
                                        parent: '7007240'))
    stub_place_doc('7007240', place_doc(id: '7007240', label: 'Florida', types: [[STATE, 'states']]))

    result = without_sleeping { Resolver.call(cape) }

    assert_equal [Ancestor.new(id: '1002200', label: 'Brevard', place_type_id: COUNTY),
                  Ancestor.new(id: '7007240', label: 'Florida', place_type_id: STATE)], result
    assert_sparql_requested 1
  end

  def test_walks_part_of_when_sparql_returns_no_rows
    stub_ancestors
    brevard = stub_place_doc('1002200', place_doc(id: '1002200', label: 'Brevard', types: [[COUNTY, 'counties']]))

    result = Resolver.call(cape)

    assert_equal %w[1002200], result.map(&:id)
    assert_sparql_requested 1
    assert_requested brevard, times: 1
  end

  def test_walks_part_of_when_no_row_has_a_parsable_ancestor
    stub_request(:post, SPARQL_URL)
      .to_return(status: 200, body: sparql_answer({ 'ancestor' => { 'type' => 'uri', 'value' => 'urn:junk' } }))
    brevard = stub_place_doc('1002200', place_doc(id: '1002200', label: 'Brevard', types: [[COUNTY, 'counties']]))

    assert_equal %w[1002200], Resolver.call(cape).map(&:id)
    assert_requested brevard, times: 1
  end

  # e.g. an answer cut short by the row limit that lacks the place's own parent
  def test_walks_part_of_when_the_answer_lacks_the_places_own_parent
    stub_ancestors(ancestor_row('7007240', 'Florida', STATE, '7012149'))
    brevard = stub_place_doc('1002200', place_doc(id: '1002200', label: 'Brevard', types: [[COUNTY, 'counties']],
                                                  parent: '7007240'))
    florida = stub_place_doc('7007240', place_doc(id: '7007240', label: 'Florida', types: [[STATE, 's']]))

    assert_equal %w[1002200 7007240], Resolver.call(cape).map(&:id)
    assert_requested brevard, times: 1
    assert_requested florida, times: 1
  end

  def test_the_walk_uses_each_documents_preferred_parent
    stub_ancestors
    stub_place_doc('1002200', place_doc(id: '1002200', label: 'Brevard', types: [[COUNTY, 'c']],
                                        parent: '7007240', other_parents: ['8725217']))
    stub_place_doc('7007240', place_doc(id: '7007240', label: 'Florida', types: [[STATE, 's']]))

    assert_equal %w[1002200 7007240], Resolver.call(cape).map(&:id)
    assert_place_not_requested('8725217')
  end

  def test_the_walk_is_capped
    stub_ancestors
    stub_walk_chain(30)
    place = place_for(id: '1', label: 'Start', types: [[CITY, 'c']], parent: '2001')

    assert_equal Resolver::MAX_DEPTH, Resolver.call(place).length
    assert_place_not_requested(2000 + Resolver::MAX_DEPTH + 1)
  end

  def test_the_walk_stops_on_a_cycle
    stub_ancestors
    stub_place_doc('2001', place_doc(id: '2001', label: 'A', types: [[STATE, 's']], parent: '2002'))
    stub_place_doc('2002', place_doc(id: '2002', label: 'B', types: [[COUNTRY, 'c']], parent: '2001'))
    place = place_for(id: '1', label: 'Start', types: [[CITY, 'c']], parent: '2001')

    assert_equal %w[2001 2002], Resolver.call(place).map(&:id)
    assert_place_requested('2001')
    assert_place_requested('2002')
  end

  def test_the_walk_stops_at_the_world_root_without_returning_it
    stub_ancestors
    stub_place_doc('1002200', place_doc(id: '1002200', label: 'Brevard', types: [[COUNTY, 'c']], parent: '1000000'))
    stub_place_doc('1000000', place_doc(id: '1000000', label: 'Top', types: [[HIERARCHY_ROOT, 'roots']],
                                        parent: '7007240'))

    assert_equal %w[1002200], Resolver.call(cape).map(&:id)
    assert_place_not_requested('7007240')
  end

  def test_the_walk_stops_at_a_missing_document
    stub_ancestors
    stub_place_doc('1002200', place_doc(id: '1002200', label: 'Brevard', types: [[COUNTY, 'c']],
                                        parent: '7007240'))
    stub_request(:get, place_url('7007240')).to_return(status: 404)

    assert_equal %w[1002200], Resolver.call(cape).map(&:id)
  end

  def test_the_walk_skips_an_unlabelled_ancestor_and_keeps_climbing
    stub_ancestors
    stub_place_doc('1002200', place_doc(id: '1002200', types: [[COUNTY, 'c']], parent: '7007240'))
    stub_place_doc('7007240', place_doc(id: '7007240', label: 'Florida', types: [[STATE, 's']]))

    result = nil
    warnings = capture_log { result = Resolver.call(cape) }

    assert_equal %w[7007240], result.map(&:id)
    assert_equal ['Getty ancestor skipped: no label'], warnings
  end

  def test_an_unavailable_ancestor_document_fails_the_whole_lookup
    stub_ancestors
    stub_request(:get, place_url('1002200')).to_return(status: 503)

    assert_raises(Geomash::Getty::UnavailableError) { without_sleeping { Resolver.call(cape) } }
  end

  def test_an_unavailable_disambiguation_document_fails_the_whole_lookup
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'),
                   ancestor_row('1002200', 'Brevard', COUNTY, '8725217'))
    stub_request(:get, place_url('1002200')).to_return(status: 503)

    assert_raises(Geomash::Getty::UnavailableError) { without_sleeping { Resolver.call(cape) } }
  end

  def test_a_missing_disambiguation_document_ends_the_chain_at_that_node
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY, '7007240'),
                   ancestor_row('1002200', 'Brevard', COUNTY, '8725217'),
                   ancestor_row('7007240', 'Florida', STATE))
    stub_request(:get, place_url('1002200')).to_return(status: 404)

    assert_equal %w[1002200], Resolver.call(cape).map(&:id)
  end

  def test_the_result_contains_only_ancestor_structs
    stub_ancestors(ancestor_row('1002200', 'Brevard', COUNTY))

    assert_instance_of Ancestor, Resolver.call(cape).first
    assert_equal %i[id label place_type_id], Ancestor.members
  end
end
