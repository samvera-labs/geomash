# frozen_string_literal: true

require 'digest'
require 'active_support'
require 'active_support/cache'

# Geomash parses free-text geographic strings; this file adds the cache setting and Cache.
module Geomash
  class << self
    attr_reader :cache_store

    # Process-wide store override: anything ActiveSupport::Cache.lookup_store
    # takes (a store, :null_store, [:memory_store, { size: 1024 }]). nil resets.
    def cache_store=(store)
      @cache_store = (ActiveSupport::Cache.lookup_store(store) unless store.nil?)
    end

    # Rails.cache when Rails is loaded, else nil (a seam for tests).
    def rails_cache = (Rails.cache if defined?(Rails) && Rails.respond_to?(:cache))
  end

  # A thin layer over an ActiveSupport cache store, used for Getty traffic.
  # Keys are `geomash/v1/<namespace>/<sha256 of the parts>`, so no input text
  # (URLs, credentials) reaches the store. Only non-nil results are written;
  # "empty" ones get the shorter cache_empty_ttl. fetch also coalesces
  # concurrent fetches of one cold key within the process.
  #
  # Configuration (config/geomash.yml, all optional):
  #   cache_enabled:   false disables caching (only the literal false does)
  #   cache_ttl:       seconds, default 604_800 (7 days)
  #   cache_empty_ttl: seconds, default 3_600 (1 hour)
  #   cache_store:     memory (alias of memory_store), null_store,
  #                    redis_cache_store or mem_cache_store; unset or "rails" means
  #                    Rails.cache when loaded, else memory. Options and any
  #                    file_store path go in Ruby: Geomash.cache_store = [...].
  module Cache
    SCHEMA_VERSION = 'v1'
    DEFAULT_TTL = 604_800
    DEFAULT_EMPTY_TTL = 3_600
    RACE_CONDITION_TTL = 10
    MEMORY_STORE_BYTES = 32 * 1024 * 1024
    STORE_NAME = /\A[a-z][a-z_]*\z/
    GUARD = Mutex.new
    private_constant :GUARD, :STORE_NAME

    class << self
      def store = Geomash.cache_store || configured_store

      def key(namespace, *parts)
        "geomash/#{SCHEMA_VERSION}/#{namespace}/#{Digest::SHA256.hexdigest(parts.join("\0"))}"
      end

      def default_ttl = setting(:cache_ttl, DEFAULT_TTL)

      def empty_ttl = setting(:cache_empty_ttl, DEFAULT_EMPTY_TTL)

      def enabled? = setting(:cache_enabled, true) != false

      # Returns the cached value for (namespace, parts) or the block's value.
      # +empty+ gets the block's value and returns true to keep it only for empty_ttl.
      def fetch(namespace, *parts, ttl: default_ttl, empty: ->(_value) { false })
        cache = usable_store
        return yield unless cache

        key = key(namespace, *parts)
        single_flight(key) do
          cache.fetch(key, expires_in: ttl, race_condition_ttl: RACE_CONDITION_TTL,
                           compress: true, skip_nil: true) do |_name, write_options|
            value = yield
            write_options.expires_in = empty_ttl if !value.nil? && empty.call(value)
            value
          end
        end
      end

      # The stored value for (namespace, parts), or nil (also when caching is off).
      def read(namespace, *parts) = usable_store&.read(key(namespace, *parts))

      # Stores a non-nil +value+; a no-op when caching is off or +value+ is nil.
      def write(namespace, *parts, value:, ttl: default_ttl)
        usable_store&.write(key(namespace, *parts), value, expires_in: ttl, compress: true) unless value.nil?
        nil
      end

      # Removes the entry for (namespace, parts); a no-op when caching is off.
      def delete(namespace, *parts)
        usable_store&.delete(key(namespace, *parts))
        nil
      end

      private

      # Best-effort coalescing of concurrent fetches of one cold key: the first
      # caller holds the key's mutex while it fetches. Later callers wait for it,
      # then fetch themselves (a warm hit, or a retry after a failure). Taking and
      # releasing the mutex run with Thread#raise deferred, so an interrupt can
      # only land in the caller's block or the wait, never between lock and
      # unlock. Waiting on a mutex this thread holds (the same key inside its own
      # block) raises ThreadError.
      def single_flight(key)
        Thread.handle_interrupt(Object => :never) do
          lock = GUARD.synchronize { flights[key] ||= Mutex.new }
          leader = lock.try_lock
          begin
            Thread.handle_interrupt(Object => :immediate) do
              lock.synchronize { nil } unless leader
              yield
            end
          ensure
            if leader
              lock.unlock
              GUARD.synchronize { flights.delete(key) if flights[key].equal?(lock) }
            end
          end
        end
      end

      def flights = (@flights ||= {})

      # The store, or nil when caching is off (disabled or a NullStore).
      def usable_store
        cache = store if enabled?
        cache unless cache.is_a?(ActiveSupport::Cache::NullStore)
      end

      def configured_store
        name = setting(:cache_store, nil).to_s
        name.empty? || name == 'rails' ? Geomash.rails_cache || named_store('memory') : named_store(name)
      end

      # One store per name per process, built by lookup_store. The error names
      # the setting only, never its value.
      def named_store(name)
        raise ArgumentError, 'invalid name' unless STORE_NAME.match?(name)

        memory = %w[memory memory_store].include?(name)
        arguments = memory ? [:memory_store, { size: MEMORY_STORE_BYTES }] : [name.to_sym]
        GUARD.synchronize { (@named_stores ||= {})[arguments.first] ||= ActiveSupport::Cache.lookup_store(*arguments) }
      rescue StandardError, LoadError
        raise ArgumentError, 'cache_store is not a supported store name (or its gem is not available)'
      end

      def setting(name, default)
        value = Geomash.config[name]
        value.nil? ? default : value
      end
    end
  end
end
