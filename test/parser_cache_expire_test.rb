# frozen_string_literal: true

require 'test_helper'

# Parser expires the cached geocoder response when a request fails. The entry
# must be removed under the key Geocoder really stored it with, which is the
# lookup's cache key (no api key) and not Geocoder::Query#url.
class ParserCacheExpireTest < ActiveSupport::TestCase
  BOYLSTON = '700 Boylston St, Boston, MA 02116'

  def setup
    super
    @backing = ActiveSupport::Cache::MemoryStore.new
    Geomash.cache_store = @backing
    @original_cache = ::Geocoder.config.cache
    ::Geocoder.configure(cache: Geomash::GeocoderCacheStore.new)
    reset_lookup_caches
  end

  def teardown
    ::Geocoder.configure(cache: @original_cache)
    reset_lookup_caches
    Geomash.cache_store = nil
    super
  end

  # Lookups memoize their Cache wrapper on first use; start each test clean.
  def reset_lookup_caches
    %i[google mapquest bing].each do |name|
      ::Geocoder::Lookup.get(name).instance_variable_set(:@cache, nil)
    end
  end

  # MemoryStore keeps its entries in @data on ActiveSupport 7.2, 8.0 and 8.1.
  def backing_keys
    @backing.instance_variable_get(:@data).keys
  end

  def with_parser_cache_enabled(value, &)
    swap_singleton(Geomash::Parser, :cache_enabled, -> { value }, &)
  end

  def over_limit
    ->(*) { raise ::Geocoder::OverQueryLimitError }
  end

  def test_expire_cached_removes_the_entry_a_real_geocoder_lookup_wrote
    stub = stub_geocoder(:google, 'Boston, MA', 'google_boston.json')

    Geomash::Parser.parse_google_api('Boston, MA')

    assert_equal 1, backing_keys.size, 'the lookup should have cached the response'

    with_parser_cache_enabled(true) { Geomash::Parser.send(:expire_cached, :google, 'Boston, MA') }

    assert_empty backing_keys
    Geomash::Parser.parse_google_api('Boston, MA')

    assert_requested(stub, times: 2) # expired, so the second call went to the provider again
  end

  def test_the_old_query_url_key_never_matched_the_stored_entry
    stub_geocoder(:google, 'Boston, MA', 'google_boston.json')
    Geomash::Parser.parse_google_api('Boston, MA')

    ::Geocoder::Lookup.get(:google).cache.expire(::Geocoder::Query.new('Boston, MA').url)

    assert_equal 1, backing_keys.size
  end

  def test_expire_cached_does_nothing_unless_parser_cache_is_enabled
    stub_geocoder(:google, 'Boston, MA', 'google_boston.json')
    Geomash::Parser.parse_google_api('Boston, MA')

    with_parser_cache_enabled(false) { Geomash::Parser.send(:expire_cached, :google, 'Boston, MA') }

    assert_equal 1, backing_keys.size
  end

  def test_expire_cached_only_removes_the_given_term
    stub_geocoder(:google, 'Boston, MA', 'google_boston.json')
    stub_geocoder(:google, 'Macedonia', 'google_macedonia.json')
    Geomash::Parser.parse_google_api('Boston, MA')
    Geomash::Parser.parse_google_api('Macedonia')

    with_parser_cache_enabled(true) { Geomash::Parser.send(:expire_cached, :google, 'Boston, MA') }

    assert_equal 1, backing_keys.size
  end

  def test_expire_cached_without_a_geocoder_cache_is_a_no_op
    ::Geocoder.configure(cache: nil)
    reset_lookup_caches

    with_parser_cache_enabled(true) do
      assert_nil Geomash::Parser.send(:expire_cached, :google, 'Boston, MA')
    end
  end

  def test_stored_keys_hold_no_url_text_or_api_key
    stub_geocoder(:google, 'Boston, MA', 'google_boston.json')
    Geomash::Parser.parse_google_api('Boston, MA')

    forbidden = %w[test-key http googleapis Boston]
    backing_keys.each do |key|
      forbidden.each { |text| refute_includes key, text }
    end
  end

  # End to end: a failing request expires the cached entry for each provider.
  def test_failing_request_expires_the_cached_response
    stub_geocoder(:google, 'Boston, MA', 'google_boston.json')
    stub_geocoder(:mapquest, BOYLSTON, 'mapquest_boylston.json')
    stub_geocoder(:bing, BOYLSTON, 'bing_boylston.json')

    [
      [:google, 'Boston, MA', ->(term) { Geomash::Parser.parse_google_api(term) }],
      [:mapquest, BOYLSTON, ->(term) { Geomash::Parser.parse_mapquest_api(term) }],
      [:bing, BOYLSTON, ->(term) { Geomash::Parser.parse_bing_api(term) }]
    ].each do |provider, term, parse|
      before = backing_keys.size
      parse.call(term)

      assert_equal before + 1, backing_keys.size, "#{provider} should have cached its response"

      with_parser_cache_enabled(true) do
        swap_singleton(::Geocoder, :search, over_limit) do
          assert_raises(::Geocoder::OverQueryLimitError) { parse.call(term) }
        end
      end

      assert_equal before, backing_keys.size, "#{provider} entry should have been expired"
    end
  end

  # The expire helper runs inside rescue blocks: a cache store that fails to
  # remove the entry must not replace the provider error being handled.
  def test_a_failing_cache_remove_does_not_replace_the_provider_error
    stub_geocoder(:google, 'Boston, MA', 'google_boston.json')
    Geomash::Parser.parse_google_api('Boston, MA')
    @backing.define_singleton_method(:delete) { |*| raise IOError, 'store down' }
    warnings = []
    logger = Object.new
    logger.define_singleton_method(:warn) { |message| warnings << message }

    with_parser_cache_enabled(true) do
      swap_singleton(Geomash, :logger, -> { logger }) do
        swap_singleton(::Geocoder, :search, over_limit) do
          assert_raises(::Geocoder::OverQueryLimitError) { Geomash::Parser.parse_google_api('Boston, MA') }
        end
      end
    end

    assert_equal ['Geocoder cache entry could not be expired'], warnings
  end

  def test_a_failing_cache_remove_is_logged_without_a_logger_configured
    failing = Object.new
    %i[delete del remove].each { |name| failing.define_singleton_method(name) { |*| raise IOError } }
    ::Geocoder.configure(cache: failing)
    reset_lookup_caches

    with_parser_cache_enabled(true) do
      swap_singleton(Geomash, :logger, -> {}) do
        assert_nil Geomash::Parser.send(:expire_cached, :google, 'Boston, MA')
      end
    end
  end
end
