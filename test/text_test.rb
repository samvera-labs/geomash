# frozen_string_literal: true

require 'test_helper'

class TextTest < ActiveSupport::TestCase
  # Expected values were generated once from stringex 2.8.6 `String#to_ascii`.
  {
    'Ma’ākel' => "Ma'akel",
    'Hồ Chí Minh' => 'Ho Chi Minh',
    'Baden-Württemberg' => 'Baden-Wurttemberg',
    'Rudolfsheim-Fünfhaus' => 'Rudolfsheim-Funfhaus',
    'Montréal' => 'Montreal',
    'São Paulo' => 'Sao Paulo',
    'Kraków' => 'Krakow',
    'Ærøskøbing' => 'AEroskobing',
    'Straße' => 'Strasse',
    'Zürich' => 'Zurich',
    "Côte d'Ivoire" => "Cote d'Ivoire",
    'Boston' => 'Boston',
    '“Quoted”' => '"Quoted"',
    'ʻOʻahu' => "'O'ahu",
    'Đà Nẵng' => 'Da Nang',
    # Maltese, Sami, Greenlandic, Catalan (stringex 2.8.6 outputs)
    'Ħamrun' => 'Hamrun',
    'Għargħur' => 'Gharghur',
    'Ŧ' => 'T',
    'ŧ' => 't',
    'ĸ' => 'k',
    'Ŀ' => 'L',
    'ŀ' => 'l',
    # Unicode spaces, digit variants, fractions
    "New\u00A0York" => 'New York',
    "a\u2009b" => 'a b',
    "a\u3000b" => 'a b',
    "a\u202Fb" => 'a b',
    'Rue²' => 'Rue2',
    '１２３' => '123',
    '₁' => '1',
    '½' => '1/2',
    '¼' => '1/4',
    '¾' => '3/4',
    '⅓' => '1/3',
    '⅞' => '7/8',
    # letters that decompose into table letters
    'Ǣ' => 'AE',
    'ǣ' => 'ae',
    'Ǽ' => 'AE',
    'ǽ' => 'ae',
    'Ǿ' => 'O',
    'ǿ' => 'o',
    'Ǯ' => 'ZH',
    'ǯ' => 'zh',
    'ŉ' => "'n",
    'ẚ' => 'a',
    # spacing diacritics
    'Sant´Angelo' => "Sant'Angelo",
    '¨a' => '"a',
    '¯a' => '-a',
    '¸a' => ',a',
    # Arabic romanization half-rings and primes
    'ʿAmmān' => "'Amman",
    'Ṭāʾif' => "Ta'if",
    'ʽa' => "'a",
    'ˈa' => "'a",
    '′' => "'",
    '″' => '"',
    # invisible characters
    "a\u00ADb" => 'ab',
    "a\u200Bb" => 'ab',
    "a\u2060b" => 'ab',
    "a\uFEFFb" => 'ab'
  }.each_with_index do |(sample, expected), index|
    define_method(:"test_ascii_matches_stringex_sample_#{index}") do
      assert_equal expected, Geomash::Text.ascii(sample)
    end
  end

  def test_nil_gives_empty_string
    assert_equal '', Geomash::Text.ascii(nil)
  end

  def test_non_latin_strings_do_not_fold_to_equal_placeholders
    refute_equal Geomash::Text.ascii('北京'), Geomash::Text.ascii('Москва')
    refute_match(/\A\?+\z/, Geomash::Text.ascii('北京'))
  end

  def test_other_characters_are_left_unchanged
    assert_equal '北京', Geomash::Text.ascii('北京')
  end

  # Not stringex parity: stringex 2.8.6 swaps the case (Ŋ -> "ng", ŋ -> "NG").
  def test_eng_keeps_its_case
    assert_equal 'Ng', Geomash::Text.ascii('Ŋ')
    assert_equal 'ng', Geomash::Text.ascii('ŋ')
  end

  def test_middle_dot_after_l_is_dropped
    assert_equal 'Mollerussa', Geomash::Text.ascii('Mol·lerussa')
  end

  def test_decomposed_latin_input_folds
    assert_equal 'Montreal', Geomash::Text.ascii("Montre\u0301al")
    assert_equal 'ex', Geomash::Text.ascii("e\u0078\u0301")
  end

  def test_kana_dakuten_is_preserved
    assert_equal 'ばし', Geomash::Text.ascii('ばし')
    assert_equal 'ぱし', Geomash::Text.ascii('ぱし')
    assert_equal 'はし', Geomash::Text.ascii('はし')
    refute_equal Geomash::Text.ascii('ばし'), Geomash::Text.ascii('はし')
  end

  def test_hangul_round_trips
    assert_equal '서울특별시', Geomash::Text.ascii('서울특별시')
    assert_equal '서울특별시', Geomash::Text.ascii('서울특별시'.unicode_normalize(:nfd))
  end

  def test_thai_and_devanagari_are_unchanged
    assert_equal 'กรุงเทพมหานคร', Geomash::Text.ascii('กรุงเทพมหานคร')
    assert_equal 'ำ', Geomash::Text.ascii('ำ')
    assert_equal 'हिन्दी', Geomash::Text.ascii('हिन्दी')
  end

  def test_greek_accents_are_preserved
    assert_equal 'Αθήνα', Geomash::Text.ascii('Αθήνα')
    assert_equal 'ά', Geomash::Text.ascii("α\u0301")
  end

  def test_zero_width_joiners_are_kept_for_non_latin_text
    assert_equal "می\u200Cخواهم", Geomash::Text.ascii("می\u200Cخواهم")
  end

  def test_result_is_a_new_string
    input = +'Boston'

    refute_same input, Geomash::Text.ascii(input)
  end
end
