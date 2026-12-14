# frozen_string_literal: true

require 'test_helper'

# Module-level behaviour of lib/geomash.rb that the pipeline tests in
# test/geomash_test.rb and the config file tests in test/no_rails_load_test.rb
# do not pin: the memoized app_root/env readers, Geomash.logger, and the exact
# calls Geomash.parse makes to Standardizer, TGN and Geonames. Everything is
# stubbed with plain Ruby objects; no request is made.
class GeomashModuleTest < ActiveSupport::TestCase
  TERM = 'Baden, Germany'
  PARSED = { original_term: TERM, standardized_term: TERM, state_part: 'Baden', country_part: 'Germany' }.freeze
  ENTERED = PARSED.merge(state_part: 'Baden-Württemberg').freeze
  SHALLOW = { id: '1', parse_depth: 1, original_string_differs: true }.freeze
  DEEP = { id: '2', parse_depth: 2, original_string_differs: false }.freeze

  def setup
    super
    @saved_app_root = Geomash.instance_variable_get(:@app_root) if Geomash.instance_variable_defined?(:@app_root)
    @had_app_root = Geomash.instance_variable_defined?(:@app_root)
    @saved_env = Geomash.instance_variable_get(:@env) if Geomash.instance_variable_defined?(:@env)
    @had_env = Geomash.instance_variable_defined?(:@env)
  end

  def teardown
    restore_ivar(:@app_root, @had_app_root, @saved_app_root)
    restore_ivar(:@env, @had_env, @saved_env)
    super
  end

  def restore_ivar(name, had, value)
    if had
      Geomash.instance_variable_set(name, value)
    elsif Geomash.instance_variable_defined?(name)
      Geomash.remove_instance_variable(name)
    end
  end

  def reset_memoized_paths
    %i[@app_root @env].each do |name|
      Geomash.remove_instance_variable(name) if Geomash.instance_variable_defined?(name)
    end
  end

  # -- app_root / env / config_path / logger (with Rails loaded) ----------------

  def test_app_root_and_env_come_from_rails_when_it_is_loaded
    reset_memoized_paths

    assert_equal Rails.root, Geomash.app_root
    assert_equal Rails.env, Geomash.env
    assert_equal File.join(Rails.root, 'config', 'geomash.yml'), Geomash.config_path
  end

  def test_app_root_and_env_are_memoized
    reset_memoized_paths
    first_root = Geomash.app_root
    first_env = Geomash.env

    swap_singleton(Rails, :root, -> { Pathname.new('/elsewhere') }) do
      swap_singleton(Rails, :env, -> { 'staging' }) do
        assert_same first_root, Geomash.app_root
        assert_same first_env, Geomash.env
      end
    end
  end

  def test_a_nil_rails_root_falls_back_to_the_current_directory
    reset_memoized_paths

    swap_singleton(Rails, :root, -> {}) do
      assert_equal '.', Geomash.app_root
      assert_equal File.join('.', 'config', 'geomash.yml'), Geomash.config_path
    end
  end

  def test_logger_is_the_rails_logger_when_rails_is_loaded
    assert_not_nil Rails.logger
    assert_same Rails.logger, Geomash.logger
  end

  def test_logger_is_nil_when_rails_has_no_logger
    swap_singleton(Rails, :logger, -> {}) do
      assert_nil Geomash.logger
    end
  end

  # -- Geomash.parse: calls made to Standardizer, TGN and Geonames --------------

  # Runs the block with Standardizer.try_with_entered_names, TGN and Geonames
  # replaced by recorders. Each fake takes the geo hash; +log+ receives
  # [name, geo hash snapshot] in call order.
  def with_fakes(log, entered:, tgn:, geonames: ->(_hash) { { id: 'g' } }, &)
    record = lambda do |name, answer|
      lambda do |hash|
        log << [name, hash.dup]
        answer.respond_to?(:call) ? answer.call(hash) : answer
      end
    end
    swap_singleton(Geomash::Standardizer, :try_with_entered_names, record.call(:entered, entered)) do
      swap_singleton(Geomash::TGN, :tgn_id_from_geo_hash, record.call(:tgn, tgn)) do
        swap_singleton(Geomash::Geonames, :geonames_id_from_geo_hash, record.call(:geonames, geonames), &)
      end
    end
  end

  def test_a_blank_first_lookup_is_retried_with_the_entered_names_and_the_retry_fills_it
    log = []
    tgn = ->(hash) { hash[:state_part] == 'Baden-Württemberg' ? DEEP.dup : nil }
    with_fakes(log, entered: ENTERED.dup, tgn: tgn) do
      stub_parser_results(TERM => PARSED) do
        result = Geomash.parse(TERM)

        assert_equal DEEP, result[:tgn]
        assert_equal 'Baden', result[:state_part]
        assert_equal({ id: 'g' }, result[:geonames])
      end
    end

    assert_equal %i[tgn entered tgn geonames], log.map(&:first)
    assert_equal 'Baden', log[0].last[:state_part]
    assert_equal 'Baden', log[1].last[:state_part]
    assert_equal 'Baden-Württemberg', log[2].last[:state_part]
    assert_equal DEEP, log[3].last[:tgn]
  end

  def test_the_entered_names_hash_is_given_the_parsed_hash_with_its_first_tgn_answer
    log = []
    with_fakes(log, entered: nil, tgn: SHALLOW.dup) do
      stub_parser_results(TERM => PARSED) do
        Geomash.parse(TERM)
      end
    end
    entered_call = log.find { |name, _| name == :entered }

    assert_equal SHALLOW, entered_call.last[:tgn]
    assert_equal 'Germany', entered_call.last[:country_part]
  end

  def test_a_blank_entered_names_result_means_no_second_tgn_lookup_and_keeps_the_first_match
    log = []
    with_fakes(log, entered: nil, tgn: SHALLOW.dup) do
      stub_parser_results(TERM => PARSED) do
        result = Geomash.parse(TERM)

        assert_equal SHALLOW, result[:tgn]
        assert_equal({ id: 'g' }, result[:geonames])
      end
    end

    assert_equal %i[tgn entered geonames], log.map(&:first)
  end

  def test_nothing_found_by_either_lookup_leaves_tgn_nil_and_still_asks_geonames
    log = []
    with_fakes(log, entered: ENTERED.dup, tgn: nil) do
      stub_parser_results(TERM => PARSED) do
        result = Geomash.parse(TERM)

        assert result.key?(:tgn)
        assert_nil result[:tgn]
        assert_equal({ id: 'g' }, result[:geonames])
      end
    end

    assert_equal %i[tgn entered tgn geonames], log.map(&:first)
  end

  # Answers TGN lookups in turn: the first for the parsed hash, the second for the entered names.
  def retry_outcome(first, second)
    answers = [first.dup, second.dup]
    with_fakes([], entered: ENTERED.dup, tgn: ->(_hash) { answers.shift }) do
      stub_parser_results(TERM => PARSED) { Geomash.parse(TERM)[:tgn] }
    end
  end

  def test_a_deeper_retry_replaces_a_differing_first_match
    assert_equal DEEP, retry_outcome(SHALLOW, DEEP)
  end

  def test_an_equally_deep_retry_does_not_replace_the_first_match
    assert_equal SHALLOW, retry_outcome(SHALLOW, SHALLOW.merge(id: '3'))
  end

  def test_a_retry_that_finds_nothing_does_not_replace_the_first_match
    assert_equal SHALLOW, retry_outcome(SHALLOW, nil)
  end

  def test_the_first_match_is_not_retried_when_it_is_exact
    log = []
    with_fakes(log, entered: refuse, tgn: DEEP.dup) do
      stub_parser_results(TERM => PARSED) do
        assert_equal DEEP, Geomash.parse(TERM)[:tgn]
      end
    end

    assert_equal %i[tgn geonames], log.map(&:first)
  end

  def test_geonames_is_asked_only_when_a_country_was_found
    log = []
    with_fakes(log, entered: refuse, tgn: refuse) do
      stub_parser_results(TERM => PARSED.except(:country_part)) do
        result = Geomash.parse(TERM)

        assert_not result.key?(:tgn)
        assert_not result.key?(:geonames)
      end
    end

    assert_empty log
  end

  def test_parse_signature_is_term_and_an_optional_parse_term_flag
    assert_equal [%i[req term], %i[opt parse_term]], Geomash.method(:parse).parameters
  end

  private

  def refuse
    ->(_hash) { flunk 'must not be asked' }
  end
end
