# frozen_string_literal: true

require 'geocoder'

module Geomash
  # Geocoder cache store backed by Geomash::Cache (so Rails.cache when Rails is
  # loaded, otherwise the in-process store).
  #
  #   ::Geocoder.configure(cache: Geomash::GeocoderCacheStore.new)
  #   ::Geocoder.configure(cache: Geomash::GeocoderCacheStore.new(ttl: 3_600))
  #
  # Geocoder hands this store request URLs, which carry API keys (Mapquest,
  # Bing, Google). The URL is therefore never used as a key or stored: entries
  # live under Geomash::Cache.key('geocoder', url), a SHA-256 digest.
  #
  # Unsupported: Geocoder's `cache.expire(:all)`. A digest cannot be turned
  # back into a URL, and Rails.cache cannot list keys, so #keys returns [] and
  # `expire(:all)` does nothing. Single-URL expiry (what Geomash::Parser uses)
  # works. To clear everything, clear the underlying cache store.
  #
  # Holds no mutable state; safe to share between threads.
  class GeocoderCacheStore < ::Geocoder::CacheStore::Base
    NAMESPACE = 'geocoder'

    def initialize(ttl: Geomash::Cache.default_ttl)
      super(nil, {})
      @ttl = ttl
    end

    def read(url)
      Geomash::Cache.read(NAMESPACE, url)
    end

    def write(url, value)
      Geomash::Cache.write(NAMESPACE, url, value: value, ttl: @ttl)
    end

    def remove(url)
      Geomash::Cache.delete(NAMESPACE, url)
    end

    # See the class comment: listing is not supported.
    def keys
      []
    end
  end
end
