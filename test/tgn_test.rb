# frozen_string_literal: true

require 'test_helper'

# get_tgn_data against Getty's recorded Linked Art / SPARQL answers
# (test/cassettes/tgn/<id>.yml). Re-record with `rake getty:record`.
class TGNTest < ActiveSupport::TestCase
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

  def tgn_data(id)
    result = with_getty_cassette("tgn/#{id}") { Geomash::TGN.get_tgn_data(id) }

    assert_not_nil result, 'get_tgn_data returned nil (cassette miss or Getty error?)'
    result
  end

  def test_atlanta_michigan
    result = tgn_data('2051159')

    assert_equal '45', result[:coords][:latitude]
    assert_equal '-84.1333', result[:coords][:longitude]
    assert_equal '45,-84.1333', result[:coords][:combined]
    assert_equal 'Atlanta', result[:hier_geo][:city]
    assert_equal 'Montmorency', result[:hier_geo][:county]
    assert_equal 'Michigan', result[:hier_geo][:state]
    assert_equal 'United States', result[:hier_geo][:country]
    assert_equal 'North and Central America', result[:hier_geo][:continent]
  end

  # Check for a weird prefLabel case of only zh-latn-pinyin-x-notone
  def test_harbin
    result = tgn_data('7002066')

    assert_equal '45.75', result[:coords][:latitude]
    assert_equal '126.65', result[:coords][:longitude]
    assert_equal '45.75,126.65', result[:coords][:combined]
    assert_equal 'Harbin', result[:hier_geo][:city]
    assert_equal 'Heilongjiang', result[:hier_geo][:province]
    assert_equal 'China', result[:hier_geo][:country]
    assert_equal 'Asia', result[:hier_geo][:continent]
    assert_nil result[:non_hier_geo]
  end

  def test_paris
    result = tgn_data('7008038')

    assert_equal '48.866667', result[:coords][:latitude]
    assert_equal '2.333333', result[:coords][:longitude]
    assert_equal '48.866667,2.333333', result[:coords][:combined]
    assert_equal 'Paris', result[:hier_geo][:city]
    assert_equal 'Île-de-France', result[:hier_geo][:region]
    assert_equal 'France', result[:hier_geo][:country]
    assert_equal 'Europe', result[:hier_geo][:continent]
    assert_nil result[:non_hier_geo]
  end

  def test_cape_canaveral
    result = tgn_data('7013534')

    assert_equal '28.45', result[:coords][:latitude]
    assert_equal '-80.5333', result[:coords][:longitude]
    assert_equal '28.45,-80.5333', result[:coords][:combined]
    assert_equal 'Brevard', result[:hier_geo][:county]
    assert_equal 'Florida', result[:hier_geo][:state]
    assert_equal 'United States', result[:hier_geo][:country]
    assert_equal 'North and Central America', result[:hier_geo][:continent]
    assert_equal 'Canaveral, Cape', result[:non_hier_geo][:value]
    assert_nil result[:non_hier_geo][:qualifier]
  end

  def test_asmara
    result = tgn_data('1089719')

    assert_equal '15.3333', result[:coords][:latitude]
    assert_equal '38.9667', result[:coords][:longitude]
    assert_equal '15.3333,38.9667', result[:coords][:combined]
    assert_equal 'Eritrea', result[:hier_geo][:country]
    assert_equal 'Asmara', result[:hier_geo][:city]
    assert_equal 'Africa', result[:hier_geo][:continent]
    assert_equal 'Ma’ākel', result[:hier_geo][:region]
    assert_nil result[:non_hier_geo]
  end

  def test_eastern_district_american_samoa
    result = tgn_data('8728596')

    assert_equal '14.26667', result[:coords][:latitude]
    assert_equal '170.65', result[:coords][:longitude]
    assert_equal '14.26667,170.65', result[:coords][:combined]
    assert_equal 'Eastern District', result[:hier_geo][:area]
    assert_equal 'American Samoa', result[:hier_geo][:territory]
    assert_equal 'Oceania', result[:hier_geo][:continent]
    assert_nil result[:non_hier_geo]
  end

  def test_unalaska
    result = tgn_data('7016024')

    assert_equal '53.8667', result[:coords][:latitude]
    assert_equal '-166.5333', result[:coords][:longitude]
    assert_equal '53.8667,-166.5333', result[:coords][:combined]
    assert_equal 'Unalaska', result[:hier_geo][:city]
    assert_equal 'Fox Islands', result[:hier_geo][:area]
    assert_equal 'Unalaska Island', result[:hier_geo][:island]
    assert_equal 'Alaska', result[:hier_geo][:state]
    assert_equal 'North and Central America', result[:hier_geo][:continent]
    assert_equal 'United States', result[:hier_geo][:country]
    assert_nil result[:non_hier_geo]
  end

  def test_invalid_identifier_returns_nil_without_a_request
    assert_nil Geomash::TGN.get_tgn_data('invalid_identifier')
    assert_not_requested :any, //
  end

  def test_coordinates_below_one_degree_keep_a_leading_zero
    result = tgn_data('7017069')

    assert_equal '47.333', result[:coords][:latitude]
    assert_equal '-0.5', result[:coords][:longitude]
  end

  def test_coordinates_near_the_equator
    result = tgn_data('1007758')

    assert_equal '0.25', result[:coords][:latitude]
    assert_equal '173.4167', result[:coords][:longitude]
  end

  def test_blue_hills_reservation_qualifier
    result = tgn_data('2181605')

    assert_equal 'Blue Hills Reservation', result[:non_hier_geo][:value]
    assert_equal 'reserve', result[:non_hier_geo][:qualifier]
  end

  def test_tiburtino_qualifier
    result = tgn_data('7593081')

    assert_equal 'Tiburtino', result[:non_hier_geo][:value]
    assert_equal 'quartiere', result[:non_hier_geo][:qualifier]
  end

  def test_morro_ayutla_qualifier
    result = tgn_data('7415273')

    assert_equal 'Morro Ayutla, Ensenada', result[:non_hier_geo][:value]
    assert_equal 'cove', result[:non_hier_geo][:qualifier]
  end

  def test_piacenza
    result = tgn_data('7004939')

    assert_equal({ coords: { latitude: '45.016667', longitude: '9.666667', combined: '45.016667,9.666667' },
                   hier_geo: { city: 'Piacenza', province: 'Piacenza', continent: 'Europe',
                               region: 'Emilia-Romagna', country: 'Italy' },
                   non_hier_geo: nil }, result)
  end
end
