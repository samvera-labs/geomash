# frozen_string_literal: true

require 'test_helper'

class GeocoderCacheStoreTest < ActiveSupport::TestCase
  URL = 'https://geocoder.example.test/search?q=Boston&key=test-key'

  def setup
    super
    @backing = ActiveSupport::Cache::MemoryStore.new
    Geomash.cache_store = @backing
    @store = Geomash::GeocoderCacheStore.new
  end

  def teardown
    Geomash.cache_store = nil
    super
  end

  def with_config(hash, &)
    config = ActiveSupport::HashWithIndifferentAccess.new(hash)
    swap_singleton(Geomash, :config, -> { config }, &)
  end

  # MemoryStore keeps its entries in @data on ActiveSupport 7.2, 8.0 and 8.1.
  def backing_keys
    @backing.instance_variable_get(:@data).keys
  end

  def test_write_then_read_round_trips
    @store.write(URL, '{"results":[]}')

    assert_equal '{"results":[]}', @store.read(URL)
    assert_nil @store.read("#{URL}&other=1")
  end

  def test_keys_never_contain_the_url_or_api_key
    @store.write(URL, 'body')
    keys = backing_keys

    refute_empty keys, 'the write should have reached the backing store'
    forbidden = %w[test-key http ? Boston example]
    keys.each do |key|
      forbidden.each { |text| refute_includes key, text }
    end

    assert_includes keys.join, Geomash::Cache.key('geocoder', URL)
  end

  def test_remove_expires_entry
    @store.write(URL, 'body')
    @store.remove(URL)

    assert_nil @store.read(URL)
  end

  def test_expire_single_url_through_geocoder_cache
    cache = ::Geocoder::Cache.new(@store, {})
    cache[URL] = 'x'

    assert_equal 'x', cache[URL]

    cache.expire(URL)

    assert_nil cache[URL]
  end

  def test_geocoder_cache_wrapper_reads_back
    cache = ::Geocoder::Cache.new(@store, {})
    cache[URL] = '{"status":"OK"}'

    assert_equal '{"status":"OK"}', cache[URL]
    assert_nil cache["#{URL}&x=1"]
  end

  def test_null_store_means_no_caching
    Geomash.cache_store = ActiveSupport::Cache::NullStore.new
    @store.write(URL, 'body')

    assert_nil @store.read(URL)
    assert_empty backing_keys
  end

  def test_ttl_is_applied
    store = Geomash::GeocoderCacheStore.new(ttl: 120)
    store.write(URL, 'body')

    travel(60) { assert_equal 'body', store.read(URL) }
    travel(180) { assert_nil store.read(URL) }
  end

  def test_default_ttl_comes_from_cache_settings
    with_config(cache_ttl: 100) do
      store = Geomash::GeocoderCacheStore.new
      store.write(URL, 'body')

      travel(60) { assert_equal 'body', store.read(URL) }
      travel(140) { assert_nil store.read(URL) }
    end
  end

  def test_keys_returns_empty_and_expire_all_is_documented
    @store.write(URL, 'body')

    assert_equal [], @store.keys
    assert_equal [], @store.urls
    ::Geocoder::Cache.new(@store, {}).expire(:all) # unsupported: a no-op, never an error

    assert_equal 'body', @store.read(URL), 'expire(:all) is documented as unsupported'
  end

  def test_autoexpire_classes_are_gone
    refute defined?(Geomash::AutoexpireCacheDalli)
    refute defined?(Geomash::AutoexpireCacheRedis)
  end

  def test_config_key_blazegraph_is_ignored
    with_config(blazegraph: { url: 'http://blazegraph.example.test' }, cache_ttl: 42) do
      assert_equal 42, Geomash::Cache.default_ttl
      assert_predicate Geomash::Cache, :enabled?
    end
  end

  # parser_cache_enabled without a configured Geocoder cache must not turn a
  # geocoding error into a NoMethodError (Lookup#cache is nil without a cache).
  def test_parser_expire_without_geocoder_cache_keeps_the_original_error
    original = ::Geocoder.config.cache
    ::Geocoder.configure(cache: nil)
    failing = ->(*) { raise ::Geocoder::OverQueryLimitError }

    # Dummy keys, so the Parser's placeholder-key early return does not apply
    # whatever config file is loaded.
    swap_singleton(Geomash::Parser, :mapquest_key, -> { 'test-key' }) do
      swap_singleton(Geomash::Parser, :bing_key, -> { 'test-key' }) do
        swap_singleton(Geomash::Parser, :cache_enabled, -> { true }) do
          swap_singleton(::Geocoder, :search, failing) do
            assert_raises(::Geocoder::OverQueryLimitError) { Geomash::Parser.parse_mapquest_api('Boston, MA') }
            assert_raises(::Geocoder::OverQueryLimitError) { Geomash::Parser.parse_bing_api('Boston, MA') }
            assert_raises(::Geocoder::OverQueryLimitError) { Geomash::Parser.parse_google_api('Boston, MA') }
          end
        end
      end
    end
  ensure
    ::Geocoder.configure(cache: original)
  end
end
