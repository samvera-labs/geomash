# frozen_string_literal: true

require 'test_helper'

class GettyVocabTest < ActiveSupport::TestCase
  Vocab = Geomash::Getty::Vocab

  # Written out by hand from the two legacy `case tgn_term_type` statements in
  # the pre-refactor lib/geomash/tgn.rb (own-place and ancestor branches),
  # deliberately NOT derived from the implementation table.
  LEGACY_IDS_BY_KEY = {
    city: %w[300008347 300008389],
    city_section: %w[300000745 300000778 300387331],
    continent: %w[300128176],
    country: %w[300128207 300387130 300387506],
    province: %w[300000774],
    region: %w[300236112 300182722 300387194 300387052 300387113 300387107],
    state: %w[300000776 300000772 300235093],
    territory: %w[300135982 300387176 300387122],
    county: %w[300000771 300387092 300387071],
    island: %w[300008791 300387062],
    area: %w[300387575 300387346 300167671 300387178 300387082 300387173 300055621
             300386853 300386831 300386832 300008178 300008804 300387131 300132348
             300387085 300387198 300008761 300387064 300000705]
  }.freeze

  test 'every id from the legacy case statements maps to its legacy key' do
    LEGACY_IDS_BY_KEY.each do |key, ids|
      ids.each do |id|
        assert_equal key, Vocab.hier_key(id, 'Some Place'), "AAT #{id} should map to #{key.inspect}"
      end
    end
  end

  test 'the table contains exactly the legacy ids (plus nothing else)' do
    expected = LEGACY_IDS_BY_KEY.values.flatten

    assert_equal expected.sort, Vocab::HIER_KEY_BY_TYPE.keys.sort
    assert_equal expected.size, expected.uniq.size, 'legacy data written out in this test has a duplicate id'
  end

  test 'only the allowed hier_geo keys are ever produced' do
    allowed = %i[city city_section continent country province region state territory county island area]

    assert_empty Vocab::HIER_KEY_BY_TYPE.values.uniq - allowed
  end

  test 'table is frozen, with String keys and Symbol values' do
    assert_predicate Vocab::HIER_KEY_BY_TYPE, :frozen?
    assert(Vocab::HIER_KEY_BY_TYPE.keys.all? { |k| k.is_a?(String) && k.frozen? })
    assert(Vocab::HIER_KEY_BY_TYPE.values.all?(Symbol))
  end

  test 'spot checks from the brief' do
    assert_equal :city, Vocab.hier_key('300008347', 'x')
    assert_equal :country, Vocab.hier_key('300128207', 'x')
  end

  test 'national district is a state only for the District of Columbia' do
    assert_equal :state, Vocab.hier_key(Vocab::NATIONAL_DISTRICT, 'District of Columbia')
    assert_equal :territory, Vocab.hier_key(Vocab::NATIONAL_DISTRICT, 'Federal Capital Territory')
    assert_equal :territory, Vocab.hier_key(Vocab::NATIONAL_DISTRICT, 'district of columbia'), 'exact match only'
    assert_equal :territory, Vocab.hier_key(Vocab::NATIONAL_DISTRICT, nil)
  end

  test 'unknown, blank and nil ids map to nil' do
    assert_nil Vocab.hier_key('300000000', 'x')
    assert_nil Vocab.hier_key('', 'x')
    assert_nil Vocab.hier_key(nil, 'x')
  end

  test 'world facet id is exposed and has no hier key' do
    assert_equal '300386699', Vocab::WORLD_FACET
    assert_nil Vocab.hier_key(Vocab::WORLD_FACET, 'World')
  end

  test 'label argument is optional' do
    assert_equal :city, Vocab.hier_key('300008347')
  end

  test 'national district id is exposed' do
    assert_equal '300387081', Vocab::NATIONAL_DISTRICT
  end

  test 'tgn_id extracts the digits of a TGN URI and is nil for anything else' do
    assert_equal '7013445', Vocab.tgn_id('https://data.getty.edu/vocab/tgn/7013445')
    assert_equal '7013445', Vocab.tgn_id('http://vocab.getty.edu/tgn/7013445')
    assert_nil Vocab.tgn_id('x')
    assert_nil Vocab.tgn_id('http://vocab.getty.edu/aat/300000776')
    assert_nil Vocab.tgn_id('http://vocab.getty.edu/tgn/7013445/extra')
    assert_nil Vocab.tgn_id(nil)
    assert_nil Vocab.tgn_id({ 'id' => 'http://vocab.getty.edu/tgn/1' })
  end

  test 'aat_id extracts the digits of an AAT URI and is nil for anything else' do
    assert_equal '300000776', Vocab.aat_id('http://vocab.getty.edu/aat/300000776')
    assert_nil Vocab.aat_id('x')
    assert_nil Vocab.aat_id('http://vocab.getty.edu/tgn/7013445')
    assert_nil Vocab.aat_id(nil)
  end

  test 'tgn_uri and aat_uri build the namespace URIs that tgn_id and aat_id read back' do
    assert_equal 'http://vocab.getty.edu/tgn/7013445', Vocab.tgn_uri('7013445')
    assert_equal 'http://vocab.getty.edu/aat/300000776', Vocab.aat_uri('300000776')
    assert_equal '7013445', Vocab.tgn_id(Vocab.tgn_uri('7013445'))
    assert_equal '300000776', Vocab.aat_id(Vocab.aat_uri('300000776'))
  end

  test 'numeric_id? accepts only all-digit values' do
    assert Vocab.numeric_id?('12')
    assert Vocab.numeric_id?(12)
    assert_not Vocab.numeric_id?('1 2')
    assert_not Vocab.numeric_id?("12\n")
    assert_not Vocab.numeric_id?('')
    assert_not Vocab.numeric_id?(nil)
    assert_not Vocab.numeric_id?('-1')
  end

  test 'place_url builds the Getty place document URL' do
    assert_equal 'https://data.getty.edu/vocab/tgn/1', Vocab.place_url('1')
    assert_equal 'https://data.getty.edu/vocab/tgn/7013445', Vocab.place_url('7013445')
  end

  test 'place_url_id accepts exactly the public place URL of an id' do
    assert_equal '2', Vocab.place_url_id('https://data.getty.edu/vocab/tgn/2')
    assert_equal '7013445', Vocab.place_url_id(Vocab.place_url('7013445'))
  end

  test 'place_url_id rejects every other shape' do
    ['http://data.getty.edu/vocab/tgn/2', '/vocab/tgn/2', 'https://data.getty.edu/vocab/tgn/2?x=1',
     'https://data.getty.edu/vocab/tgn/2#f', 'https://data.getty.edu:8443/vocab/tgn/2',
     'https://u@data.getty.edu/vocab/tgn/2', 'https://other.example/vocab/tgn/2',
     'https://data.getty.edu/vocab/aat/2', 'https://data.getty.edu/vocab/tgn/2 ', 'https://data.getty.edu/vocab/tgn/0002',
     '%%%', '', nil, 2].each do |url|
      assert_nil Vocab.place_url_id(url), url.inspect
    end
  end

  test 'top_type? is true for the World facet and the hierarchy root only' do
    assert Vocab.top_type?('300386699')
    assert Vocab.top_type?('300387516')
    assert_not Vocab.top_type?('300008347')
    assert_not Vocab.top_type?(nil)
  end

  test 'the place-type lists used for label searches are frozen' do
    lists = [Vocab::COUNTRY_TYPES, Vocab::US_STATE_TYPES, Vocab::OTHER_STATE_TYPES, Vocab::CITY_TYPES,
             Vocab::NEIGHBORHOOD_TYPES, Vocab::NEIGHBORHOOD_OR_PLACE_TYPES]

    assert(lists.all?(&:frozen?))
    assert_equal %w[300000776 300387081], Vocab::US_STATE_TYPES
  end
end
