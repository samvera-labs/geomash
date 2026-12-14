# frozen_string_literal: true

require 'test_helper'

class CacheTest < ActiveSupport::TestCase
  def setup
    @store = ActiveSupport::Cache::MemoryStore.new
    Geomash.cache_store = @store
  end

  def teardown
    Geomash.cache_store = nil
  end

  def with_config(hash, &)
    config = ActiveSupport::HashWithIndifferentAccess.new(hash)
    swap_singleton(Geomash, :config, -> { config }, &)
  end

  def test_key_is_namespaced_and_hashed_and_hides_inputs
    key = Geomash::Cache.key('getty/place', 'secret-token', 'https://example.test/?q=1')

    assert_match %r{\Ageomash/v1/getty/place/\h{64}\z}, key
    refute_includes key, 'secret-token'
    refute_includes key, '?'
    refute_includes key, 'example'
  end

  def test_key_is_stable_and_depends_on_every_part
    assert_equal Geomash::Cache.key('ns', 'a', 'b'), Geomash::Cache.key('ns', 'a', 'b')
    refute_equal Geomash::Cache.key('ns', 'a', 'b'), Geomash::Cache.key('ns', 'a', 'c')
    refute_equal Geomash::Cache.key('ns', 'a', 'b'), Geomash::Cache.key('ns', 'ab')
    refute_equal Geomash::Cache.key('ns', 'a'), Geomash::Cache.key('other', 'a')
  end

  def test_fetch_runs_block_once_for_same_parts
    calls = 0
    first = Geomash::Cache.fetch('ns', '7000874') { (calls += 1) && { 'id' => 1 } }
    second = Geomash::Cache.fetch('ns', '7000874') { (calls += 1) && { 'id' => 2 } }

    assert_equal 1, calls
    assert_equal({ 'id' => 1 }, first)
    assert_equal first, second
  end

  def test_different_parts_are_cached_separately
    calls = 0
    Geomash::Cache.fetch('ns', 'a') { calls += 1 }
    Geomash::Cache.fetch('ns', 'b') { calls += 1 }

    assert_equal 2, calls
  end

  def test_nil_result_is_not_cached
    calls = 0

    2.times { assert_nil(Geomash::Cache.fetch('ns', 'x') { calls += 1 and nil }) }

    assert_equal 2, calls
    assert_nil @store.read(Geomash::Cache.key('ns', 'x'))
  end

  def test_exception_is_not_cached
    calls = 0
    assert_raises(RuntimeError) do
      Geomash::Cache.fetch('ns', 'x') do
        calls += 1
        raise 'boom'
      end
    end

    assert_equal 'ok', Geomash::Cache.fetch('ns', 'x') {
      calls += 1
      'ok'
    }
    assert_equal 2, calls
  end

  def test_exception_releases_the_key_lock
    assert_raises(RuntimeError) { Geomash::Cache.fetch('ns', 'x') { raise 'boom' } }

    thread = Thread.new { Geomash::Cache.fetch('ns', 'x') { 'ok' } }

    assert thread.join(5), 'second caller blocked on a lock left behind by the failure'
    assert_equal 'ok', thread.value
  end

  def test_empty_result_uses_short_ttl
    empty = :empty?.to_proc
    key = Geomash::Cache.key('ns', 'none')
    full_key = Geomash::Cache.key('ns', 'some')

    Geomash::Cache.fetch('ns', 'none', empty:) { [] }
    Geomash::Cache.fetch('ns', 'some', empty:) { [1] }

    assert_equal [], @store.read(key)
    assert_equal [1], @store.read(full_key)

    travel Geomash::Cache.empty_ttl + 60 do
      assert_nil @store.read(key), 'empty result should have expired after empty_ttl'
      assert_equal [1], @store.read(full_key), 'non-empty result should still be cached'
    end
    travel Geomash::Cache.default_ttl + 60 do
      assert_nil @store.read(full_key)
    end
  end

  def test_explicit_ttl_is_honoured
    key = Geomash::Cache.key('ns', 'short')
    Geomash::Cache.fetch('ns', 'short', ttl: 120) { 'v' }

    travel 60 do
      assert_equal 'v', @store.read(key)
    end
    travel 180 do
      assert_nil @store.read(key)
    end
  end

  def test_ttl_defaults
    with_config({}) do
      assert_equal 604_800, Geomash::Cache.default_ttl
      assert_equal 3_600, Geomash::Cache.empty_ttl
    end
  end

  def test_ttls_come_from_config
    with_config(cache_ttl: 100, cache_empty_ttl: 10) do
      assert_equal 100, Geomash::Cache.default_ttl
      assert_equal 10, Geomash::Cache.empty_ttl
    end
  end

  def test_null_store_is_respected_block_runs_each_time
    Geomash.cache_store = ActiveSupport::Cache::NullStore.new
    calls = 0
    3.times { Geomash::Cache.fetch('ns', 'x') { calls += 1 } }

    assert_equal 3, calls
  end

  def test_disabled_by_config_skips_store
    calls = 0
    with_config(cache_enabled: false) do
      2.times { Geomash::Cache.fetch('ns', 'x') { calls += 1 } }
    end

    assert_equal 2, calls
    assert_nil @store.read(Geomash::Cache.key('ns', 'x'))
  end

  def test_only_literal_false_disables_the_cache
    calls = 0
    with_config(cache_enabled: nil) do
      2.times { Geomash::Cache.fetch('ns', 'x') { calls += 1 } }
    end

    assert_equal 1, calls
  end

  def test_read_write_round_trip
    assert_nil Geomash::Cache.read('ns', 'a', 'b')
    Geomash::Cache.write('ns', 'a', 'b', value: { 'id' => 1 })

    assert_equal({ 'id' => 1 }, Geomash::Cache.read('ns', 'a', 'b'))
    assert_equal({ 'id' => 1 }, @store.read(Geomash::Cache.key('ns', 'a', 'b')))
    assert_nil Geomash::Cache.read('ns', 'a', 'c')
  end

  def test_write_honours_ttl
    Geomash::Cache.write('ns', 'short', value: 'v', ttl: 120)
    Geomash::Cache.write('ns', 'long', value: 'v')

    travel(180) do
      assert_nil Geomash::Cache.read('ns', 'short')
      assert_equal 'v', Geomash::Cache.read('ns', 'long')
    end
  end

  def test_write_skips_nil
    Geomash::Cache.write('ns', 'x', value: nil)

    assert_empty @store.instance_variable_get(:@data)
  end

  def test_delete_removes_the_entry
    Geomash::Cache.write('ns', 'x', value: 'v')
    Geomash::Cache.delete('ns', 'x')

    assert_nil Geomash::Cache.read('ns', 'x')
  end

  def test_read_write_delete_are_noops_when_disabled
    Geomash::Cache.write('ns', 'x', value: 'v')
    with_config(cache_enabled: false) do
      assert_nil Geomash::Cache.read('ns', 'x')
      Geomash::Cache.write('ns', 'y', value: 'v')
      Geomash::Cache.delete('ns', 'x')
    end

    assert_nil @store.read(Geomash::Cache.key('ns', 'y'))
    assert_equal 'v', Geomash::Cache.read('ns', 'x'), 'delete must not run while disabled'
  end

  def test_read_write_delete_respect_null_store
    Geomash.cache_store = ActiveSupport::Cache::NullStore.new

    Geomash::Cache.write('ns', 'x', value: 'v')

    assert_nil Geomash::Cache.read('ns', 'x')
    Geomash::Cache.delete('ns', 'x')
  end

  def test_read_write_use_the_memory_fallback_without_rails
    Geomash.cache_store = nil
    swap_singleton(Geomash, :rails_cache, -> {}) do
      Geomash::Cache.write('ns', 'fallback-rw', value: 'v')

      assert_equal 'v', Geomash::Cache.read('ns', 'fallback-rw')
      Geomash::Cache.delete('ns', 'fallback-rw')

      assert_nil Geomash::Cache.read('ns', 'fallback-rw')
    end
  end

  def test_without_rails_falls_back_to_memory_store
    Geomash.cache_store = nil
    swap_singleton(Geomash, :rails_cache, -> {}) do
      store = Geomash::Cache.store

      assert_instance_of ActiveSupport::Cache::MemoryStore, store
      assert_same store, Geomash::Cache.store, 'fallback store must be created once, not per call'

      calls = 0
      2.times { Geomash::Cache.fetch('ns', 'fallback-check') { calls += 1 } }

      assert_equal 1, calls
    end
  end

  def test_fallback_store_is_created_once_across_threads
    Geomash.cache_store = nil
    swap_singleton(Geomash, :rails_cache, -> {}) do
      stores = Array.new(10) { Thread.new { Geomash::Cache.store } }.map(&:value)

      assert_equal 1, stores.map(&:object_id).uniq.size
    end
  end

  def test_rails_cache_is_used_when_present
    Geomash.cache_store = nil
    rails_store = ActiveSupport::Cache::MemoryStore.new

    swap_singleton(Geomash, :rails_cache, -> { rails_store }) do
      assert_same rails_store, Geomash::Cache.store
    end
  end

  def test_config_memory_forces_the_in_process_store
    Geomash.cache_store = nil
    rails_store = ActiveSupport::Cache::MemoryStore.new
    swap_singleton(Geomash, :rails_cache, -> { rails_store }) do
      with_config(cache_store: 'memory') do
        refute_same rails_store, Geomash::Cache.store
        assert_instance_of ActiveSupport::Cache::MemoryStore, Geomash::Cache.store
      end
    end
  end

  def test_cache_store_accepts_lookup_store_arguments
    Geomash.cache_store = :null_store

    assert_instance_of ActiveSupport::Cache::NullStore, Geomash.cache_store

    Geomash.cache_store = [:memory_store, { size: 1024 }]

    assert_instance_of ActiveSupport::Cache::MemoryStore, Geomash.cache_store
    assert_same Geomash.cache_store, Geomash::Cache.store

    Geomash.cache_store = nil

    assert_nil Geomash.cache_store
  end

  def test_config_cache_store_name_selects_the_store
    Geomash.cache_store = nil
    rails_store = ActiveSupport::Cache::MemoryStore.new
    swap_singleton(Geomash, :rails_cache, -> { rails_store }) do
      with_config(cache_store: 'null_store') do
        assert_instance_of ActiveSupport::Cache::NullStore, Geomash::Cache.store
      end
      with_config(cache_store: 'memory') do
        assert_instance_of ActiveSupport::Cache::MemoryStore, Geomash::Cache.store
        refute_same rails_store, Geomash::Cache.store
      end
      with_config(cache_store: 'memory_store') do
        assert_same Geomash::Cache.store, Geomash::Cache.store
      end
    end
  end

  def test_file_store_needs_an_explicit_path_so_the_config_name_is_refused
    Geomash.cache_store = nil
    with_config(cache_store: 'file_store') do
      error = assert_raises(ArgumentError) { Geomash::Cache.store }

      assert_includes error.message, 'cache_store'
    end
  end

  def test_an_unknown_store_name_raises_a_clear_error
    Geomash.cache_store = nil
    with_config(cache_store: 'bogus_secret_store') do
      error = assert_raises(ArgumentError) { Geomash::Cache.store }

      assert_includes error.message, 'cache_store'
      refute_includes error.message, 'bogus_secret_store'
    end
  end

  def test_explicit_cache_store_overrides_rails_cache
    swap_singleton(Geomash, :rails_cache, -> { ActiveSupport::Cache::MemoryStore.new }) do
      assert_same @store, Geomash::Cache.store
    end
  end

  def test_rails_cache_seam_returns_rails_cache_when_rails_is_loaded
    assert defined?(Rails), 'Combustion should have loaded Rails'
    assert_same Rails.cache, Geomash.rails_cache
  end

  def test_compressed_large_values_round_trip_on_memory_and_null_stores
    value = { 'bindings' => Array.new(2_000) { |i| { 'id' => i.to_s, 'label' => 'x' * 40 } } }

    [ActiveSupport::Cache::MemoryStore.new, ActiveSupport::Cache::NullStore.new].each do |store|
      Geomash.cache_store = store

      2.times { assert_equal value, Geomash::Cache.fetch('big', store.class.name) { value } }
    end
  end

  def test_concurrent_fetch_single_upstream_call
    calls = 0
    guard = Mutex.new
    results = Array.new(10) do
      Thread.new do
        Geomash::Cache.fetch('ns', 'hot') do
          sleep 0.05
          guard.synchronize { calls += 1 }
          'value'
        end
      end
    end.map(&:value)

    assert_equal ['value'] * 10, results
    assert_equal 1, calls
  end

  def test_concurrent_fetches_of_different_keys_do_not_block_each_other
    started = Queue.new
    release = Queue.new
    slow = Thread.new do
      Geomash::Cache.fetch('ns', 'slow') do
        started << true
        release.pop
        'slow'
      end
    end
    started.pop

    fast = Thread.new { Geomash::Cache.fetch('ns', 'fast') { 'fast' } }

    assert fast.join(5), 'unrelated key was blocked by a slow fetch'
    assert_equal 'fast', fast.value
  ensure
    release << true
    slow&.join(5)
  end

  BLOCK_SECONDS = 0.2
  WAITERS = 6

  # Runs +WAITERS+ threads at once against one hot key whose block takes
  # BLOCK_SECONDS and then fails or returns nil. Returns [elapsed, calls].
  def run_failing_hot_key
    calls = 0
    guard = Mutex.new
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Array.new(WAITERS) do
      Thread.new do
        Geomash::Cache.fetch('ns', 'failing-hot') do
          guard.synchronize { calls += 1 }
          sleep BLOCK_SECONDS
          yield
        end
      rescue RuntimeError
        :raised
      end
    end.each(&:join)
    [Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, calls]
  end

  def test_waiters_do_not_serialize_behind_a_failing_leader
    elapsed, calls = run_failing_hot_key { raise 'upstream down' }

    assert_operator elapsed, :<, BLOCK_SECONDS * 2.5, "waiters ran one after another (#{elapsed.round(2)}s)"
    assert_equal WAITERS, calls, 'every waiter should retry its own block after the leader failed'
    assert_nil @store.read(Geomash::Cache.key('ns', 'failing-hot'))
  end

  def test_waiters_do_not_serialize_behind_a_nil_leader
    elapsed, calls = run_failing_hot_key { nil }

    assert_operator elapsed, :<, BLOCK_SECONDS * 2.5, "waiters ran one after another (#{elapsed.round(2)}s)"
    assert_equal WAITERS, calls
    assert_nil @store.read(Geomash::Cache.key('ns', 'failing-hot'))
  end

  def test_nested_fetches_from_many_threads_complete_with_correct_values
    threads = Array.new(10) do
      Thread.new do
        Geomash::Cache.fetch('outer', 'doc') do
          first = Geomash::Cache.fetch('inner', 'a') do
            sleep 0.01
            'A'
          end
          second = Geomash::Cache.fetch('inner', 'b') do
            sleep 0.01
            'B'
          end
          "#{first}#{second}"
        end
      end
    end

    assert(threads.all? { |t| t.join(10) }, 'nested fetches deadlocked')
    assert_equal ['AB'] * 10, threads.map(&:value)
  end

  class InterruptedLeader < StandardError; end

  # Waits until +thread+ is asleep inside the cache's single-flight wait, so
  # the caller knows it is blocked on the key and not somewhere earlier.
  def wait_until_waiting_on_key(thread, seconds = 5)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    blocked = -> { thread.status == 'sleep' && thread.backtrace.to_a.any? { |line| line.include?('single_flight') } }
    Thread.pass until blocked.call || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

    assert blocked.call, 'thread never blocked on the key'
  end

  def test_an_asynchronous_raise_in_a_leader_does_not_wedge_the_key
    started = Queue.new
    finish = Queue.new
    outcome = Queue.new
    leader = Thread.new do
      Geomash::Cache.fetch('ns', 'interrupted') do
        started << true
        finish.pop
        'never'
      end
    rescue InterruptedLeader
      outcome << :interrupted
      finish.pop # stay alive: a live thread must not keep the key locked
    end
    started.pop
    leader.raise(InterruptedLeader)

    assert_equal :interrupted, outcome.pop(timeout: 5)
    assert_nil @store.read(Geomash::Cache.key('ns', 'interrupted')), 'an interrupted leader must cache nothing'
    later = Thread.new { Geomash::Cache.fetch('ns', 'interrupted') { 'fresh' } }

    assert later.join(5), 'key stayed locked after the leader was interrupted'
    assert_equal 'fresh', later.value
  ensure
    finish << true
    leader&.join(5)
  end

  def test_a_killed_leader_does_not_wedge_the_key
    started = Queue.new
    leader = Thread.new { Geomash::Cache.fetch('ns', 'killed') { started << true and sleep } }
    started.pop
    leader.kill
    leader.join(5)

    assert_nil @store.read(Geomash::Cache.key('ns', 'killed')), 'a killed leader must cache nothing'
    later = Thread.new { Geomash::Cache.fetch('ns', 'killed') { 'fresh' } }

    assert later.join(5), 'key stayed locked after the leader was killed'
    assert_equal 'fresh', later.value
  end

  def test_an_asynchronous_raise_in_a_waiter_does_not_disturb_the_leader_or_the_key
    started = Queue.new
    finish = Queue.new
    leader = Thread.new { Geomash::Cache.fetch('ns', 'waited') { started << true and finish.pop and 'led' } }
    started.pop
    outcome = Queue.new
    waiter = Thread.new do
      Geomash::Cache.fetch('ns', 'waited') { 'never runs' }
    rescue InterruptedLeader
      outcome << :interrupted
    end
    wait_until_waiting_on_key(waiter)
    waiter.raise(InterruptedLeader)

    assert_equal :interrupted, outcome.pop(timeout: 5)
    finish << true

    assert_equal 'led', leader.value
    assert_equal 'led', Geomash::Cache.fetch('ns', 'waited') { 'again' }
  ensure
    finish << true
    leader&.join(5)
    waiter&.join(5)
  end

  def test_same_key_recursion_raises_and_leaves_the_key_usable
    assert_raises(ThreadError) do
      Geomash::Cache.fetch('ns', 'loop') { Geomash::Cache.fetch('ns', 'loop') { 'inner' } }
    end

    thread = Thread.new { Geomash::Cache.fetch('ns', 'loop') { 'ok' } }

    assert thread.join(5), 'key stayed locked after a recursive fetch failed'
    assert_equal 'ok', thread.value
  end
end
