# frozen_string_literal: true

require 'test_helper'
require 'json'

class GettyGetTgnDataTest < ActiveSupport::TestCase
  include GettyDocs

  ID = '7013534'

  def setup
    super
    Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new
  end

  def teardown
    Geomash.cache_store = nil
    super
  end

  def cape_document
    File.read(File.join(GETTY_FIXTURE_DIR, 'place_7013534.json'))
  end

  def stub_cape
    stub_request(:get, place_url(ID)).to_return(status: 200, body: cape_document)
  end

  def cape_ancestors
    stub_ancestors(ancestor_row('1002200', 'Brevard', '300000771', '7007240'),
                   ancestor_row('7007240', 'Florida', '300000776', '7012149'),
                   ancestor_row('7012149', 'United States', '300128207', '1000001'),
                   ancestor_row('1000001', 'North and Central America', '300128176'))
  end

  def without_sleeping(&)
    swap_singleton(Kernel, :sleep, ->(*) {}, &)
  end

  class CapturedLog
    attr_reader :messages

    def initialize
      @messages = []
    end

    def warn(message)
      @messages << message
    end
  end

  def test_returns_the_documented_hash
    stub_cape
    cape_ancestors

    assert_equal({ coords: { latitude: '28.45', longitude: '-80.5333', combined: '28.45,-80.5333' },
                   hier_geo: { county: 'Brevard', state: 'Florida', country: 'United States',
                               continent: 'North and Central America' },
                   non_hier_geo: { value: 'Canaveral, Cape', qualifier: nil } },
                 Geomash::TGN.get_tgn_data(ID))
  end

  def test_trims_whitespace_around_the_id
    stub = stub_cape
    cape_ancestors

    assert_instance_of Hash, Geomash::TGN.get_tgn_data(" #{ID}\n")
    assert_requested stub, times: 1
  end

  def test_accepts_an_integer_id
    stub_cape
    cape_ancestors

    assert_instance_of Hash, Geomash::TGN.get_tgn_data(ID.to_i)
  end

  def test_invalid_ids_return_nil_without_any_request
    ['invalid_identifier', '', '   ', nil, '70x13', '-7013534', '7013534/../1', '70 13', '7013.5'].each do |bad|
      assert_nil Geomash::TGN.get_tgn_data(bad), bad.inspect
    end
    assert_not_requested :any, //
  end

  def test_a_missing_place_returns_nil
    stub_request(:get, place_url(ID)).to_return(status: 404)

    assert_nil Geomash::TGN.get_tgn_data(ID)
    assert_not_requested :post, SPARQL_URL
  end

  def test_an_unavailable_getty_returns_nil_and_logs_a_generic_warning
    stub_request(:get, place_url(ID)).to_return(status: 503)
    log = CapturedLog.new

    result = swap_singleton(Geomash, :logger, -> { log }) { without_sleeping { Geomash::TGN.get_tgn_data(ID) } }

    assert_nil result
    refute_empty log.messages
    log.messages.each { |message| refute_includes message, ID }
  end

  def test_an_unavailable_ancestor_lookup_returns_nil_rather_than_a_partial_hierarchy
    stub_cape
    stub_request(:post, SPARQL_URL).to_return(status: 503)
    stub_request(:get, place_url('1002200')).to_return(status: 503)

    assert_nil(without_sleeping { Geomash::TGN.get_tgn_data(ID) })
  end

  def test_a_place_without_label_and_type_returns_nil
    stub_request(:get, place_url('5')).to_return(status: 200, body: JSON.generate(place_doc(id: '5')))

    assert_nil Geomash::TGN.get_tgn_data('5')
    assert_not_requested :post, SPARQL_URL
  end

  def test_the_world_root
    stub_request(:get, place_url('1000000'))
      .to_return(status: 200, body: File.read(File.join(GETTY_FIXTURE_DIR, 'place_no_parent.json')))

    assert_equal({ coords: nil, hier_geo: nil, non_hier_geo: { value: 'World', qualifier: nil } },
                 Geomash::TGN.get_tgn_data('1000000'))
    assert_not_requested :post, SPARQL_URL
  end

  def test_the_result_is_cached
    stub = stub_cape
    sparql = cape_ancestors
    first = Geomash::TGN.get_tgn_data(ID)
    second = Geomash::TGN.get_tgn_data(ID)

    assert_equal first, second
    assert_requested stub, times: 1
    assert_requested sparql, times: 1
  end

  def test_a_failed_lookup_is_not_cached
    stub_request(:get, place_url(ID)).to_return(status: 503).times(Geomash::Getty::Client::MAX_ATTEMPTS)
                                     .then.to_return(status: 200, body: cape_document)
    cape_ancestors

    assert_nil(without_sleeping { Geomash::TGN.get_tgn_data(ID) })
    assert_instance_of Hash, Geomash::TGN.get_tgn_data(ID)
  end
end
