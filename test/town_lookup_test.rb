# frozen_string_literal: true

require 'test_helper'

class TownLookupTest < ActiveSupport::TestCase
  def test_MA_lookup
    result = Geomash::TownLookup.state_town_lookup('MA', 'This test was written in Boston, MA.')
    assert_equal '7013445', result

    result = Geomash::TownLookup.state_town_lookup('MA', 'This test was written in East Boston, MA.')
    assert_equal '7015009', result
  end

  def test_longest_match_wins
    assert_equal '7015009', Geomash::TownLookup.state_town_lookup('MA', 'East Boston')
    assert_equal '7013445', Geomash::TownLookup.state_town_lookup('MA', 'Boston')
  end

  def test_longest_match_wins_among_single_word_towns
    assert_equal '2050815', Geomash::TownLookup.state_town_lookup('MA', 'Wareham, MA')
    assert_equal '2050814', Geomash::TownLookup.state_town_lookup('MA', 'Ware, MA')
  end

  def test_accepts_symbol_state_key
    assert_equal '7013445', Geomash::TownLookup.state_town_lookup(:MA, 'Boston')
  end

  def test_no_matching_town_returns_nil
    assert_nil Geomash::TownLookup.state_town_lookup('MA', 'Nowhere at all')
  end

  def test_unknown_state_returns_nil
    assert_nil Geomash::TownLookup.state_town_lookup('ZZ', 'Boston')
  end

  def test_nil_state_returns_nil
    assert_nil Geomash::TownLookup.state_town_lookup(nil, 'Boston')
  end

  def test_blank_or_nil_string_returns_nil
    assert_nil Geomash::TownLookup.state_town_lookup('MA', nil)
    assert_nil Geomash::TownLookup.state_town_lookup('MA', '')
    assert_nil Geomash::TownLookup.state_town_lookup('MA', '   ')
  end
end
