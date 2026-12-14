# frozen_string_literal: true

require 'test_helper'

# Mapquest support is deprecated: one generic warning per process, and only when
# a request to Mapquest is really about to be made.
class DeprecationTest < ActiveSupport::TestCase
  TERM = 'Springfield, Illinois'
  KEY = 'secret-mapquest-key'

  def setup
    super
    Geomash::Deprecation.reset!
    @silenced = Geomash.deprecator.silenced
    @behavior = Geomash.deprecator.behavior
    Geomash.deprecator.silenced = false
    @messages = []
    Geomash.deprecator.behavior = ->(message, *) { @messages << message }
  end

  def teardown
    Geomash.deprecator.behavior = @behavior
    Geomash.deprecator.silenced = @silenced
    Geomash::Deprecation.reset!
    super
  end

  def test_deprecator_is_memoized_and_named
    assert_same Geomash.deprecator, Geomash.deprecator
    assert_kind_of ActiveSupport::Deprecation, Geomash.deprecator
  end

  def test_two_mapquest_calls_warn_once
    stub_geocoder(:mapquest, TERM, 'mapquest_tokyo.json')

    with_mapquest_key(KEY) do
      Geomash::Parser.parse_mapquest_api(TERM)
      Geomash::Parser.parse_mapquest_api(TERM)
    end

    assert_equal 1, @messages.size
  end

  def test_the_warning_is_generic
    stub_geocoder(:mapquest, TERM, 'mapquest_tokyo.json')

    with_mapquest_key(KEY) { Geomash::Parser.parse_mapquest_api(TERM) }

    message = @messages.first

    assert_includes message, 'Mapquest'
    assert_includes message, 'bing_key or google_key'
    assert_not_includes message, KEY
    assert_not_includes message, TERM
  end

  def test_assert_deprecated_sees_the_warning
    stub_geocoder(:mapquest, TERM, 'mapquest_tokyo.json')

    Geomash.deprecator.behavior = @behavior
    assert_deprecated(/Mapquest/, Geomash.deprecator) do
      with_mapquest_key(KEY) { Geomash::Parser.parse_mapquest_api(TERM) }
    end
  end

  def test_no_warning_without_a_mapquest_key
    with_mapquest_key(nil) { Geomash::Parser.parse_mapquest_api(TERM) }

    assert_empty @messages
  end

  def test_no_warning_when_the_term_never_reaches_mapquest
    with_mapquest_key(KEY) { Geomash::Parser.parse_mapquest_api('Manchester, NH') }

    assert_empty @messages
  end

  def test_the_warning_can_be_silenced
    stub_geocoder(:mapquest, TERM, 'mapquest_tokyo.json')
    Geomash.deprecator.silenced = true

    with_mapquest_key(KEY) { Geomash::Parser.parse_mapquest_api(TERM) }

    assert_empty @messages
  end

  private

  def with_mapquest_key(key, &)
    settings = { mapquest_key: key }.compact.with_indifferent_access
    swap_singleton(Geomash, :config, -> { settings }, &)
  end
end
