# frozen_string_literal: true

require 'test_helper'

class ParserTest < ActiveSupport::TestCase
  def test_dedup_geo
    sample_array = ['Saigon, Vietnam', 'Saigon (Vietnam)', 'Vietnam', 'Vietnam, Party']
    result = Geomash::Standardizer.dedup_geo(sample_array)

    assert_equal ['Saigon, Vietnam', 'Vietnam', 'Vietnam, Party'], result

    result = Geomash::Standardizer.dedup_geo(sample_array, true)

    assert_equal ['Saigon, Vietnam', 'Vietnam, Party'], result

    sample_array << 'Some Place, Vietnam'
    result = Geomash::Standardizer.dedup_geo(sample_array)

    assert_equal ['Saigon, Vietnam', 'Vietnam', 'Vietnam, Party', 'Some Place, Vietnam'], result

    result = Geomash::Standardizer.dedup_geo(sample_array, true)

    assert_equal ['Saigon, Vietnam', 'Vietnam, Party', 'Some Place, Vietnam'], result

    # sample_array << 'Some Place, Vietnam, Saigon'
    # result = Geomash::Standardizer.dedup_geo(sample_array, true)
    # assert_equal ['Some Place, Vietnam, Saigon'], result
  end

  def test_geographic_parser
    # Nil results... problem cases
    result = Geomash::Standardizer.parse_for_geographic_term('Yuma Indians')

    assert_equal '', result

    result = Geomash::Standardizer.parse_for_geographic_term('Yuma Indians--Woodworking')

    assert_equal '', result

    result = Geomash::Standardizer.parse_for_geographic_term('Norway maple')

    assert_equal '', result

    result = Geomash::Standardizer.parse_for_geographic_term('Some Value--German Engineering--Cars')

    assert_equal '', result

    result = Geomash::Standardizer.parse_for_geographic_term('Art, Japanese')

    assert_equal '', result

    # Normal cases
    result = Geomash::Standardizer.parse_for_geographic_term(
      'Palmer (Mass) - history or Stores (retail trade) - Palmer, Mass'
    )

    assert_equal 'Palmer, Mass', result

    result = Geomash::Standardizer.parse_for_geographic_term('Naroden Etnografski Muzeĭ (Sofia, Bulgaria)--Catalogs')

    assert_equal 'Naroden Etnografski Muzeĭ, Sofia, Bulgaria', result

    result = Geomash::Standardizer.parse_for_geographic_term('Germany')

    assert_equal 'Germany', result

    result = Geomash::Standardizer.parse_for_geographic_term('United States')

    assert_equal 'United States', result

    result = Geomash::Standardizer.parse_for_geographic_term('South Korea')

    assert_equal 'South Korea', result

    result = Geomash::Standardizer.parse_for_geographic_term('Blah (North Korea)')

    assert_equal 'Blah, North Korea', result

    result = Geomash::Standardizer.parse_for_geographic_term('Massachusetts > Hampden (county) > Chicopee')

    assert_equal 'Massachusetts, Hampden, county, Chicopee', result

    result = Geomash::Standardizer.parse_for_geographic_term('Massachusetts &gt; Hampden (county) &gt; Chicopee')

    assert_equal 'Massachusetts, Hampden, county, Chicopee', result
  end

  def test_geographic_standardizer
    result = Geomash::Standardizer.standardize_geographic_term('Massachusetts > Hampden (county) > Chicopee')

    assert_equal 'Massachusetts, Hampden, Chicopee', result

    result = Geomash::Standardizer.standardize_geographic_term('Massachusetts &gt; Hampden (county) &gt; Chicopee')

    assert_equal 'Massachusetts, Hampden, Chicopee', result
  end
end

# Characterization of Standardizer's public methods (outputs recorded from the
# code as it was before the modernization) plus the Integer/Float and no-ActionView
# behaviour that replaced the Fixnum/ActionView code.
class StandardizerCharacterizationTest < ActiveSupport::TestCase
  Standardizer = Geomash::Standardizer

  PARSE_FOR_GEOGRAPHIC_TERM = {
    'Hanoi (Vietnam)' => 'Hanoi, Vietnam',
    'Springfield, Massachusetts' => 'Springfield, Massachusetts',
    'Women--Employment--Massachusetts--Holyoke' => 'Holyoke,Massachusetts',
    'Abbeville (France)--History--20th century.' => 'Abbeville, France',
    'Boston, Mass.--History' => 'Boston, Mass.',
    'Stores (retail trade) - Palmer, Mass' => 'Palmer, Mass',
    'Canada--Quebec--Montreal' => 'Montreal,Quebec,Canada',
    'Cooking--Italy' => 'Italy',
    '' => ''
  }.freeze

  STANDARDIZE_GEOGRAPHIC_TERM = {
    'Boston, Mass.; (USA)' => 'Boston, Mass., USA',
    'Springfield (Mass.)' => 'Springfield, Mass.',
    'Paris,, France' => 'Paris, France',
    '[Boston], Mass' => '[Boston], Mass',
    'Boston > Mass > USA' => 'Boston, Mass, USA',
    'Hanoi (Vietnam' => nil,
    ',. Boston, MA' => 'Boston, MA',
    'a----b' => 'a--b',
    '' => ''
  }.freeze

  def test_parse_for_geographic_term_outputs
    PARSE_FOR_GEOGRAPHIC_TERM.each do |input, expected|
      assert_equal expected, Standardizer.parse_for_geographic_term(input), input
    end
  end

  def test_parse_for_geographic_term_ignores_overlong_strings
    assert_equal '', Standardizer.parse_for_geographic_term("Paris, France#{'x' * 130}")
  end

  def test_standardize_geographic_term_outputs
    STANDARDIZE_GEOGRAPHIC_TERM.each do |input, expected|
      if expected.nil?
        assert_nil Standardizer.standardize_geographic_term(input), input
      else
        assert_equal expected, Standardizer.standardize_geographic_term(input), input
      end
    end
  end

  def test_standardize_geographic_term_does_not_change_its_argument
    input = +'Boston > Mass > USA'
    Standardizer.standardize_geographic_term(input)

    assert_equal 'Boston > Mass > USA', input
  end

  DEDUP_GEO = [
    [['Boston, MA', 'Boston', 'MA'], ['Boston, MA', 'Boston', 'MA'], ['Boston, MA']],
    [['Hanoi, Vietnam', 'Vietnam', 'Hanoi (Vietnam)'], ['Hanoi, Vietnam', 'Vietnam'], ['Hanoi, Vietnam']],
    [['Paris, France', 'Paris, Texas', 'France'], ['Paris, France', 'Paris, Texas', 'France'],
     ['Paris, France', 'Paris, Texas']],
    [['A, B', 'A, B'], ['A, B'], ['A, B']],
    [[], [], []],
    [['Hanoi, Vietnam', 'Hanoi, Vietnam', 'Hanoi', 'Vietnam'], ['Hanoi, Vietnam', 'Hanoi', 'Vietnam'],
     ['Hanoi, Vietnam']]
  ].freeze

  def test_dedup_geo_outputs_in_both_modes
    DEDUP_GEO.each do |list, plain, aggressive|
      assert_equal plain, Standardizer.dedup_geo(list), list.inspect
      assert_equal aggressive, Standardizer.dedup_geo(list, true), list.inspect
    end
  end

  def test_dedup_geo_leaves_its_argument_and_frozen_strings_alone
    list = ['Boston, MA', 'Boston']

    assert_equal ['Boston, MA'], Standardizer.dedup_geo(list, true)
    assert_equal ['Boston, MA', 'Boston'], list
  end

  def check(attributes)
    Standardizer.parsed_and_original_check({ original_term: 'x' }.merge(attributes))
  end

  def test_parsed_and_original_check_keeps_the_original_for_street_coords_and_detail
    assert_equal true, check(standardized_term: 'Boston, MA', street_part: '1 Main')
    assert_equal true, check(standardized_term: 'Boston, MA', coords: '1,2')
    assert_equal true, check(standardized_term: 'A, B, C, D')
    assert_equal true, check(standardized_term: 'A, B, C', neighborhood_part: nil)
    assert_equal true, check(standardized_term: 'A, B', city_part: nil)
    assert_equal true, check(standardized_term: 'Paris 75')
  end

  def test_parsed_and_original_check_treats_a_county_as_a_short_term
    county = { standardized_term: 'A, B, C', neighborhood_part: nil, city_part: 'B' }

    assert_equal false, check(county.merge(original_term: 'x county'))
    assert_equal true, check(county.merge(original_term: 'x'))
    assert_equal false, check(county.merge(original_term: 'x', neighborhood_part: 'B'))
  end

  def test_parsed_and_original_check_outside_the_united_states
    france = { country_part: 'France', state_part: nil }

    assert_equal false, check(france.merge(standardized_term: 'Paris, France', city_part: 'Paris'))
    assert_equal true, check(france.merge(standardized_term: 'Paris', city_part: 'Lyon'))
    assert_equal false, check(france.merge(standardized_term: 'Paris', city_part: nil))
    assert_equal false, check(standardized_term: 'Zürich', country_part: 'Switzerland', city_part: 'Zurich')
  end

  def test_parsed_and_original_check_in_the_united_states
    assert_equal false, check(standardized_term: 'Boston', country_part: 'United States', city_part: 'Boston')
    assert_equal false, check(standardized_term: 'Boston', country_part: 'United States', city_part: 'Boston',
                              neighborhood_part: 'Dorchester')
  end

  def test_try_with_entered_names_prefers_the_neighborhood
    hash = { standardized_term: 'Boston, Dorchester, MA', neighborhood_part: 'Dorchester', city_part: 'Boston',
             tgn: 5 }

    assert_equal hash.merge(tgn: nil), Standardizer.try_with_entered_names(hash)
    assert_equal 5, hash[:tgn]
  end

  def entered(key, **attributes)
    Standardizer.try_with_entered_names(attributes)[key]
  end

  def test_try_with_entered_names_restores_the_accents_of_the_entered_name
    assert_equal 'Zürich', entered(:city_part, standardized_term: 'Zürich, Switzerland',
                                               city_part: 'Zurich', state_part: 'X')
    assert_equal 'São', entered(:neighborhood_part, standardized_term: 'São Paulo, Brazil',
                                                    neighborhood_part: 'Sao', city_part: 'x')
    assert_equal 'Massachusetts', entered(:state_part, standardized_term: 'Boston, Massachusetts',
                                                       state_part: 'Massachusetts')
  end

  def test_try_with_entered_names_keeps_a_name_that_is_not_in_the_entered_string
    result = Standardizer.try_with_entered_names(standardized_term: 'Boston, Massachusetts', city_part: 'Nowhere',
                                                 state_part: 'Massachusetts')

    assert_equal 'Nowhere', result[:city_part]
    assert_nil result[:tgn]
    assert_equal 'Nope', entered(:neighborhood_part, standardized_term: 'Boston, Dorchester',
                                                     neighborhood_part: 'Nope', city_part: 'Boston')
  end

  def test_try_with_entered_names_without_any_place_part_is_nil
    assert_nil Standardizer.try_with_entered_names(standardized_term: 'Boston, Massachusetts', country_part: 'USA')
  end

  UTF8_ENCODE = {
    "<b>Bo&amp;ston</b>\n" => 'Bo&ston',
    "a\tb\r\nc<br/>d<br />e<br>f" => 'a b c d ef',
    '<script>alert(1)</script>x' => 'x',
    '<style>p{}</style>z' => 'z',
    'caf&eacute; &#233; &lt;b&gt;' => 'café é <b>',
    'a < b' => 'a < b',
    '1 < 2 > 0' => '1 < 2 > 0',
    '<p>x</p> <i>y' => 'x y',
    '&amp;lt;' => '&lt;',
    'Zürich' => 'Zürich',
    '<!-- c -->k' => 'k',
    "<a href='x'>l</a>" => 'l',
    '5 > 3 <b>bold</b>' => '5 > 3 bold',
    '<div>one</div><div>two</div>' => 'onetwo',
    '&#x41;&#66;' => 'AB',
    '' => ''
  }.freeze

  def test_utf8_encode_strips_markup_and_decodes_entities
    UTF8_ENCODE.each do |input, expected|
      assert_equal expected, Standardizer.utf8Encode(input), input.inspect
      assert_equal expected, Standardizer.utf8_encode(input), input.inspect
    end
  end

  # The result is plain text: escape it before rendering it as HTML.
  def test_utf8_encode_returns_plain_text_not_html
    assert_equal '<b>Boston</b>', Standardizer.utf8_encode('&lt;b&gt;Boston&lt;/b&gt;')
    assert_equal 'Boston', Standardizer.utf8_encode('<script>x</script>Boston')
  end

  def test_utf8_encode_of_non_strings
    assert_equal '', Standardizer.utf8Encode(nil)
    assert_equal '5', Standardizer.utf8Encode(5)
  end

  def test_strip_value_of_blank_values_is_nil
    [nil, '', '  ', false].each { |value| assert_nil Standardizer.strip_value(value), value.inspect }
  end

  def test_strip_value_of_numbers_is_the_integer_string
    assert_equal '5', Standardizer.strip_value(5)
    assert_equal '5', Standardizer.strip_value(5.0)
    assert_equal '5', Standardizer.strip_value(5.7)
    assert_equal '-3', Standardizer.strip_value(-3)
    assert_equal '12345678901234567890', Standardizer.strip_value(12_345_678_901_234_567_890)
    assert_equal '100000000000000000000', Standardizer.strip_value(1e20)
  end

  def test_strip_value_of_strings
    assert_equal 'x', Standardizer.strip_value(' x ')
    assert_equal 'a b', Standardizer.strip_value("a\r\nb")
    assert_equal 'Bo&ston', Standardizer.strip_value('<b>Bo&amp;ston</b>')
    assert_equal 'sym', Standardizer.strip_value(:sym)
  end

  # Values derived from the documented steps of LCSHize (the old code raised
  # NameError on Fixnum for every non-Float input, so there was nothing to record).
  LCSHIZE = {
    'Boston.' => 'Boston',
    'Boston .' => 'Boston',
    'boston--history.' => 'Boston--history',
    'Foo - bar' => 'Foo--bar',
    'Foo — bar' => 'Foo--bar',
    'Foo – bar' => 'Foo--bar',
    'Foo - - bar' => 'Foo--bar',
    'Foo -- bar ' => 'Foo--bar',
    'Foo --  bar.' => 'Foo--bar',
    'U.S.' => 'U.S.',
    'Etc, etc.' => 'Etc, etc.',
    'a' => 'A',
    'élan vital' => 'Élan vital',
    ' Bar' => 'Bar',
    "Foo\tbar" => 'Foo bar'
  }.freeze

  def test_lcshize_outputs
    LCSHIZE.each do |input, expected|
      assert_equal expected, Standardizer.LCSHize(input), input
      assert_equal expected, Standardizer.lcshize(input), input
    end
  end

  def test_lcshize_accepts_frozen_strings
    assert_equal 'Boston', Standardizer.LCSHize('boston.')
  end

  def test_public_names_and_arities_are_unchanged
    expected = { parse_for_geographic_term: 1, standardize_geographic_term: 1, dedup_geo: -2,
                 parsed_and_original_check: 1, LCSHize: 1, lcshize: 1, strip_value: 1, utf8Encode: 1,
                 utf8_encode: 1, try_with_entered_names: 1 }

    expected.each { |name, arity| assert_equal arity, Standardizer.method(name).arity, name.to_s }
  end
end
