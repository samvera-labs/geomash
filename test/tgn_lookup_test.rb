# frozen_string_literal: true

require 'test_helper'

# TGN.tgn_id_from_geo_hash against Getty's recorded SPARQL answers
# (test/cassettes/tgn_lookup/<name>.yml). Re-record with
# `rake getty:record TEST=test/tgn_lookup_test.rb`.
#
# Each case is a hand-built geo hash (what the geocoder step would hand over for
# the quoted input) and the TGN id the original live test expected for it.
class TGNLookupTest < ActiveSupport::TestCase
  def setup
    super
    # A fresh cache per test so every cassette holds all the requests its
    # lookup needs, whatever order the tests run in.
    Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new
  end

  def teardown
    Geomash.cache_store = nil
    super
  end

  def test_a_redirect_on_the_sparql_answer_returns_nil_instead_of_raising
    stub = stub_request(:post, 'https://data.getty.edu/vocab/sparql')
           .to_return(status: 302, headers: { 'Location' => 'https://example.test/elsewhere' })

    result = Geomash::TGN.tgn_id_from_geo_hash(geo_hash('Paris, France', country_part: 'France'))

    assert_nil result
    assert_requested stub, times: 1
  end

  def geo_hash(term, **parts)
    { original_term: term, standardized_term: term }.merge(parts)
  end

  def lookup(cassette, hash)
    result = with_getty_cassette("tgn_lookup/#{cassette}") { Geomash::TGN.tgn_id_from_geo_hash(hash) }

    assert_not_nil result, 'tgn_id_from_geo_hash returned nil (cassette miss or Getty error?)'
    result
  end

  def assert_lookup(cassette, hash, id:, depth:, differs:)
    result = lookup(cassette, hash)

    assert_equal id, result[:id]
    assert_equal depth, result[:parse_depth]
    assert_equal differs, result[:original_string_differs]
    assert_equal "https://data.getty.edu/vocab/tgn/#{id}", result[:rdf]
  end

  # 'Cranberry industry--Massachusetts--History'
  def test_massachusetts
    assert_lookup('massachusetts',
                  geo_hash('Massachusetts', state_part: 'Massachusetts', country_part: 'United States'),
                  id: '7007517', depth: 2, differs: false)
  end

  # 'Massachusetts > Hampden (county) > Chicopee'
  def test_chicopee
    assert_lookup('chicopee',
                  geo_hash('Chicopee', city_part: 'Chicopee', state_part: 'Massachusetts',
                                       country_part: 'United States'),
                  id: '2049596', depth: 3, differs: false)
  end

  # '15. Bezirk (Rudolfsheim-Fünfhaus, Vienna, Austria)--Exhibitions'. 7003321 is the
  # city of Vienna: Getty has no neighborhood of that name, so the lookup stops there.
  def test_vienna_neighborhood
    assert_lookup('vienna_neighborhood',
                  geo_hash('15. Bezirk (Rudolfsheim-Fünfhaus, Vienna, Austria)',
                           city_part: 'Vienna', state_part: 'Vienna',
                           neighborhood_part: 'Rudolfsheim-Fünfhaus', country_part: 'Austria'),
                  id: '7003321', depth: 3, differs: true)
  end

  # 'Synagogues--Germany--Baden-Württemberg--Directories'. The geocoder spells the
  # state without the umlaut; the pipeline then retries with the entered spelling.
  def test_baden_wurttemberg
    assert_lookup('baden_wurttemberg',
                  geo_hash('Baden-Württemberg, Germany', state_part: 'Baden-Württemberg',
                                                         country_part: 'Germany'),
                  id: '7003692', depth: 2, differs: true)
  end

  # 'Lettering--United States--History--19th century'
  def test_united_states
    assert_lookup('united_states', geo_hash('United States', country_part: 'United States'),
                  id: '7012149', depth: 1, differs: false)
  end

  # 'Abbeville (France)--History--20th century.'
  def test_abbeville_france
    assert_lookup('abbeville_france',
                  geo_hash('Abbeville (France)', city_part: 'Abbeville', state_part: 'Hauts-de-France',
                                                 country_part: 'France'),
                  id: '7010587', depth: 3, differs: false)
  end

  # 'Boston, MA'
  def test_boston
    assert_lookup('boston',
                  geo_hash('Boston, MA', city_part: 'Boston', state_part: 'Massachusetts',
                                         country_part: 'United States'),
                  id: '7013445', depth: 3, differs: false)
  end

  # 'New York, NY'
  def test_new_york
    assert_lookup('new_york',
                  geo_hash('New York, NY', city_part: 'New York', state_part: 'New York',
                                           country_part: 'United States'),
                  id: '7007567', depth: 3, differs: false)
  end

  # 'Washington, DC'
  def test_washington_dc
    assert_lookup('washington_dc',
                  geo_hash('Washington, DC', city_part: 'Washington', state_part: 'District of Columbia',
                                             country_part: 'United States'),
                  id: '7013962', depth: 3, differs: false)
  end

  # 'Roxbury (Boston, Mass.)'
  def test_roxbury
    assert_lookup('roxbury',
                  geo_hash('Roxbury (Boston, Mass.)', neighborhood_part: 'Roxbury', city_part: 'Boston',
                                                      state_part: 'Massachusetts', country_part: 'United States'),
                  id: '7015002', depth: 4, differs: false)
  end

  # 'Vietnam'
  def test_vietnam
    assert_lookup('vietnam', geo_hash('Vietnam', country_part: 'Vietnam'),
                  id: '1000145', depth: 1, differs: false)
  end

  # 'Fenway (Boston, Mass.)': the geocoder located a point, so the place is
  # only an approximation of the entered string.
  def test_fenway_boston
    assert_lookup('fenway_boston',
                  geo_hash('Fenway (Boston, Mass.)', city_part: 'Boston', state_part: 'Massachusetts',
                                                     country_part: 'United States',
                                                     coords: { latitude: '42.3467', longitude: '-71.0972' }),
                  id: '7013445', depth: 3, differs: true)
  end

  # 'Tokyo, Japan': Getty has no state-level Tokyo, so only the country matches.
  def test_tokyo_japan
    assert_lookup('tokyo_japan',
                  geo_hash('Tokyo, Japan', state_part: 'Tokyo', country_part: 'Japan'),
                  id: '1000120', depth: 1, differs: true)
  end

  # 'Atlanta, MI': the Michigan Atlanta, not the Georgia one.
  def test_atlanta_michigan
    assert_lookup('atlanta_michigan',
                  geo_hash('Atlanta, MI', city_part: 'Atlanta', state_part: 'Michigan',
                                          country_part: 'United States'),
                  id: '2051159', depth: 3, differs: false)
  end

  # 'Korea'
  def test_south_korea
    assert_lookup('south_korea', geo_hash('Korea', country_part: 'South Korea'),
                  id: '7000299', depth: 1, differs: false)
  end

  # 'Northern Ireland'
  def test_northern_ireland
    assert_lookup('northern_ireland',
                  geo_hash('Northern Ireland', state_part: 'Northern Ireland', country_part: 'United Kingdom'),
                  id: '7002448', depth: 2, differs: false)
  end

  # 'Ho Chi Minh City (Vietnam)'
  def test_ho_chi_minh_city
    assert_lookup('ho_chi_minh_city',
                  geo_hash('Ho Chi Minh City (Vietnam)', city_part: 'Ho Chi Minh City', state_part: 'Ho Chi Minh',
                                                         country_part: 'Vietnam'),
                  id: '7001069', depth: 3, differs: false)
  end

  # 'Chestnut Hill, Massachusetts': "Newton", not "Newtown" (which has an alternate name of Newton).
  def test_chestnut_hill_newton
    assert_lookup('chestnut_hill_newton',
                  geo_hash('Chestnut Hill, Massachusetts', neighborhood_part: 'Chestnut Hill', city_part: 'Newton',
                                                           state_part: 'Massachusetts',
                                                           country_part: 'United States'),
                  id: '7032056', depth: 4, differs: false)
  end
end
