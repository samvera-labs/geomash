# frozen_string_literal: true

require 'test_helper'

class GettySparqlTest < ActiveSupport::TestCase
  Sparql = Geomash::Getty::Sparql

  # Tiny structural check: an even count of unescaped double quotes and
  # balanced braces (braces inside string literals are ignored).
  def assert_well_formed(query)
    quotes, braces = scan_structure(query)

    assert_predicate quotes, :even?, "unbalanced quotes in #{query}"
    assert_equal 0, braces, "unbalanced braces in #{query}"
  end

  def scan_structure(query)
    quotes = braces = 0
    in_string = escaped = false
    query.each_char do |char|
      if in_string
        in_string = false if char == '"' && !escaped
        quotes += 1 unless in_string || escaped
        escaped = char == '\\' && !escaped
      elsif char == '"'
        in_string = true
        quotes += 1
      else
        braces += { '{' => 1, '}' => -1 }.fetch(char, 0)
      end
    end
    [quotes, braces]
  end

  test 'prefixes are frozen and cover crm rdfs tgn and aat' do
    assert_predicate Sparql::PREFIXES, :frozen?
    assert_includes Sparql::PREFIXES, 'PREFIX crm: <http://www.cidoc-crm.org/cidoc-crm/>'
    assert_includes Sparql::PREFIXES, 'PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>'
    assert_includes Sparql::PREFIXES, 'PREFIX tgn: <http://vocab.getty.edu/tgn/>'
    assert_includes Sparql::PREFIXES, 'PREFIX aat: <http://vocab.getty.edu/aat/>'
  end

  test 'literal leaves single quotes alone' do
    assert_equal %("O'Fallon"), Sparql.literal("O'Fallon")
  end

  test 'literal escapes double quotes and backslashes' do
    assert_equal '"a\\"b\\\\c"', Sparql.literal('a"b\\c')
  end

  test 'literal escapes newline carriage return and tab' do
    assert_equal '"a\\nb"', Sparql.literal("a\nb")
    assert_equal '"a\\rb"', Sparql.literal("a\rb")
    assert_equal '"a\\tb"', Sparql.literal("a\tb")
  end

  test 'literal escapes other control characters as unicode escapes' do
    assert_equal '"a\\u0001b"', Sparql.literal("a\u0001b")
    assert_equal '"\\u007F"', Sparql.literal("\u007F")
  end

  test 'literal treats nil as the empty string' do
    assert_equal '""', Sparql.literal(nil)
  end

  test 'literal keeps non-ascii text verbatim' do
    assert_equal '"Hồ Chí Minh"', Sparql.literal('Hồ Chí Minh')
  end

  test 'exact_label_filter downcases, keeps accents and uses no regex' do
    filter = Sparql.exact_label_filter(:l, 'Hồ Chí Minh')

    assert_equal 'FILTER(LCASE(STR(?l)) = "hồ chí minh")', filter
    refute_match(/regex/i, filter)
  end

  test 'exact_label_filter treats regex metacharacters as plain text' do
    filter = Sparql.exact_label_filter('label', 'St. (Louis)*')

    assert_equal 'FILTER(LCASE(STR(?label)) = "st. (louis)*")', filter
    refute_match(/regex/i, filter)
  end

  test 'exact_label_filter rejects invalid variable names' do
    ['', '1l', 'l l', 'l)', 'l; DROP', '?l', nil].each do |var|
      assert_raises(ArgumentError, "expected #{var.inspect} to be rejected") do
        Sparql.exact_label_filter(var, 'x')
      end
    end
  end

  test 'exact_label_filter is well formed' do
    assert_well_formed Sparql.exact_label_filter(:l, 'a"b} {')
  end

  test 'ancestors_query targets the place with a transitive falls-within path' do
    query = Sparql.ancestors_query('7013534')

    assert_includes query, 'tgn:7013534'
    assert_includes query, 'P89_falls_within+'
    assert_includes query, 'PREFIX'
    assert_includes query, '?ancestor'
    assert_includes query, '?label'
    assert_includes query, '?type'
    refute_match(/skos|gvp/i, query)
  end

  test 'ancestors_query also asks for the preferred English name' do
    query = Sparql.ancestors_query('7013534')

    assert_includes query, '?label_en'
    assert_includes query, 'aat:300388277'
    assert_includes query, 'P140i_was_attributed_by'
    assert_match(/OPTIONAL \{[^}]*\?label_en[^}]*\}/m, query)
  end

  test 'ancestors_query accepts an integer id' do
    assert_includes Sparql.ancestors_query(7_013_534), 'tgn:7013534'
  end

  test 'ancestors_query rejects anything that is not all digits' do
    ['7013534; DROP', '', 'abc', nil, '12 34', "123\n", '-1'].each do |id|
      assert_raises(ArgumentError, "expected #{id.inspect} to be rejected") do
        Sparql.ancestors_query(id)
      end
    end
  end

  test 'ancestors_query is well formed' do
    assert_well_formed Sparql.ancestors_query('7013534')
  end

  test 'place_search_query selects ids by exact label, type and ancestors' do
    query = Sparql.place_search_query(label: 'Boston', type_ids: %w[300008347 300008389],
                                      within: %w[7012149])

    assert_includes query, 'PREFIX'
    assert_includes query, '?id'
    assert_includes query, 'aat:300008347'
    assert_includes query, 'aat:300008389'
    assert_includes query, 'tgn:7012149'
    assert_includes query, 'P89_falls_within+'
    assert_includes query, 'FILTER(LCASE(STR('
    assert_includes query, '"boston"'
    assert_match(/LIMIT \d+/, query)
    refute_match(/skos|gvp|regex/i, query)
  end

  test 'place_search_query works without a within restriction' do
    query = Sparql.place_search_query(label: 'Japan', type_ids: %w[300128207])

    refute_includes query, 'P89_falls_within'
    assert_includes query, '"japan"'
  end

  test 'place_search_query keeps a hostile label inside one escaped literal' do
    hostile = 'a" } UNION { ?s ?p ?o'
    query = Sparql.place_search_query(label: hostile, type_ids: %w[300008347])

    assert_includes query, '"a\\" } union { ?s ?p ?o"'
    refute_includes query, hostile
    refute_includes query, hostile.downcase
    refute_includes query.gsub('\\"', ''), 'UNION'
    assert_well_formed query
  end

  test 'place_search_query rejects invalid type and within ids' do
    ['abc', '300008347 }', '', nil].each do |bad|
      assert_raises(ArgumentError, "type #{bad.inspect}") do
        Sparql.place_search_query(label: 'x', type_ids: [bad])
      end
      assert_raises(ArgumentError, "within #{bad.inspect}") do
        Sparql.place_search_query(label: 'x', type_ids: %w[300008347], within: [bad])
      end
    end
  end

  test 'place_search_query requires at least one type' do
    assert_raises(ArgumentError) { Sparql.place_search_query(label: 'x', type_ids: []) }
  end

  test 'place_search_query with preferred_label_only false differs' do
    preferred = Sparql.place_search_query(label: 'Newton', type_ids: %w[300008347])
    any = Sparql.place_search_query(label: 'Newton', type_ids: %w[300008347],
                                    preferred_label_only: false)

    refute_equal preferred, any
    assert_well_formed any
  end

  test 'place_search_query is well formed' do
    assert_well_formed Sparql.place_search_query(label: "O'Fallon", type_ids: %w[300008347],
                                                 within: %w[7012149 2051159])
  end

  test 'place_search_query with max_depth walks a bounded number of parent steps' do
    one = Sparql.place_search_query(label: 'Ohio', type_ids: %w[300000776], within: %w[7012149], max_depth: 1)
    two = Sparql.place_search_query(label: 'Ohio', type_ids: %w[300000776], within: %w[7012149], max_depth: 2)

    assert_includes one, '?place crm:P89_falls_within tgn:7012149 .'
    refute_includes one, 'P89_falls_within+'
    assert_includes two, '?place (crm:P89_falls_within | crm:P89_falls_within/crm:P89_falls_within) tgn:7012149 .'
    refute_includes two, 'P89_falls_within+'
    assert_well_formed two
  end

  test 'place_search_query rejects a max_depth that is not a small positive integer' do
    [0, -1, 6, 1.5, '2', [1]].each do |depth|
      assert_raises(ArgumentError, "max_depth #{depth.inspect}") do
        Sparql.place_search_query(label: 'x', type_ids: %w[300000776], within: %w[7012149], max_depth: depth)
      end
    end
  end
end
