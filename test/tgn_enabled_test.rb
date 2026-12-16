# frozen_string_literal: true

require 'test_helper'

class TGNEnabledTest < ActiveSupport::TestCase
  def with_config(hash, &)
    config = ActiveSupport::HashWithIndifferentAccess.new(hash)
    swap_singleton(Geomash, :config, -> { config }, &)
  end

  def test_enabled_when_config_true
    with_config(tgn_enabled: true) { assert_equal true, Geomash::TGN.tgn_enabled? }
  end

  def test_enabled_when_key_absent
    with_config(geonames_username: 'test-user') { assert_equal true, Geomash::TGN.tgn_enabled? }
  end

  def test_disabled_when_config_false
    with_config(tgn_enabled: false) { assert_equal false, Geomash::TGN.tgn_enabled? }
  end

  def test_tgn_enabled_alias_matches
    [{ tgn_enabled: true }, { tgn_enabled: false }, {}].each do |hash|
      with_config(hash) { assert_equal Geomash::TGN.tgn_enabled?, Geomash::TGN.tgn_enabled }
    end
  end

  def test_lookups_return_nil_without_any_request_when_disabled
    WebMock.reset!
    with_config(tgn_enabled: false) do
      assert_nil Geomash::TGN.get_tgn_data('2051159')
      assert_nil Geomash::TGN.tgn_id_from_geo_hash({ country_part: 'United States' })
    end
    # Any host, any method: not a single request may even be attempted.
    assert_not_requested :any, //
  end
end
