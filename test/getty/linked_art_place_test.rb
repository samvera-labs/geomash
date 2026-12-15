# frozen_string_literal: true

require 'test_helper'
require 'json'

class GettyLinkedArtPlaceTest < ActiveSupport::TestCase
  include GettyDocs

  Place = Geomash::Getty::LinkedArtPlace
  Vocab = Geomash::Getty::Vocab

  ENGLISH = Vocab::ENGLISH
  PINYIN = Vocab::PINYIN
  OTHER_LANGUAGE = '300388401' # Hebrew

  def fixture_place(name)
    Place.new(JSON.parse(File.read(File.join(GETTY_FIXTURE_DIR, name))))
  end

  # A Name entry. +via+ is how Getty marks the preferred term: on the Name's own
  # classified_as, or by an AttributeAssignment (used when a language is given).
  def term(content, language: nil, preferred: :classified_as)
    entry = { 'type' => 'Name', 'content' => content }
    entry['language'] = [concept(language).merge('type' => 'Language')] if language
    case preferred
    when :classified_as then entry['classified_as'] = [concept(Vocab::PREFERRED_TERM, 'preferred term')]
    when :attributed_by
      entry['attributed_by'] = { 'assigned' => [concept(Vocab::PREFERRED_TERM)], 'type' => 'AttributeAssignment' }
    end
    entry
  end

  def place_with(**parts)
    Place.new(parts.transform_keys(&:to_s))
  end

  def place_with_names(*names)
    place_with(identified_by: names)
  end

  # -- construction ---------------------------------------------------------

  test 'a nil or non-Hash document raises ArgumentError' do
    assert_raises(ArgumentError) { Place.new(nil) }
    assert_raises(ArgumentError) { Place.new('{}') }
    assert_raises(ArgumentError) { Place.new([]) }
  end

  test 'an empty document yields nil for everything without raising' do
    place = Place.new({})

    assert_nil place.id
    assert_nil place.label
    assert_nil place.coords
    assert_nil place.place_type_id
    assert_nil place.place_type_label
    assert_nil place.parent_id
  end

  test 'malformed values of the wrong type yield nil rather than raising' do
    place = place_with(id: 7, identified_by: 'oops', classified_as: 'oops', defined_by: %w[POINT],
                       part_of: 'oops')

    assert_nil place.id
    assert_nil place.label
    assert_nil place.coords
    assert_nil place.place_type_id
    assert_nil place.parent_id

    junk = place_with(identified_by: [nil, 'x', 3], classified_as: [nil, 'x', { 'id' => 5 }], part_of: [nil, 'x', {}])

    assert_nil junk.id
    assert_nil junk.label
    assert_nil junk.place_type_id
    assert_nil junk.parent_id
  end

  # -- Cape Canaveral (real document, trimmed) ------------------------------

  test 'reads the Cape Canaveral document' do
    place = fixture_place('place_7013534.json')

    assert_equal '7013534', place.id
    assert_equal 'Canaveral, Cape', place.label
    assert_equal({ latitude: '28.45', longitude: '-80.5333', combined: '28.45,-80.5333' }, place.coords)
    assert_equal '300008850', place.place_type_id
    assert_equal 'capes (landforms)', place.place_type_label
    assert_equal '1002200', place.parent_id
  end

  test 'classified_as entries that are not place types are ignored' do
    # 'physical features' (300387105) comes first in the document but is not a place type.
    assert_equal '300008850', fixture_place('place_7013534.json').place_type_id
  end

  # -- Harbin (real document, trimmed): many languages and place types ------

  test 'prefers the English preferred term in a multilingual document' do
    place = fixture_place('place_7002066.json')

    assert_equal '7002066', place.id
    assert_equal 'Harbin', place.label
    assert_equal '1001290', place.parent_id
    assert_equal({ latitude: '45.75', longitude: '126.65', combined: '45.75,126.65' }, place.coords)
  end

  test 'preferred place type wins over earlier non-preferred ones' do
    place = fixture_place('place_7002066.json')

    assert_equal '300008347', place.place_type_id
    assert_equal 'inhabited places', place.place_type_label
  end

  test 'pinyin-only document returns the pinyin preferred term' do
    document = JSON.parse(File.read(File.join(GETTY_FIXTURE_DIR, 'place_pinyin_only.json')))
    preferred = document['identified_by'].select do |entry|
      marks = [entry['classified_as'], entry.dig('attributed_by', 'assigned')].flatten.compact
      marks.any? { |mark| mark['id'].end_with?(Vocab::PREFERRED_TERM) }
    end

    assert_equal [[PINYIN]], preferred.map { |entry| entry['language'].map { |l| l['id'].split('/').last } },
                 'fixture must contain only a pinyin preferred term'

    assert_equal 'Harbin', Place.new(document).label
  end

  # -- Parentless place (real World root) -----------------------------------

  test 'a place without part_of or coordinates has nil parent_id and coords' do
    place = fixture_place('place_no_parent.json')

    assert_equal '1000000', place.id
    assert_equal 'Top of the TGN hierarchy', place.label
    assert_nil place.parent_id
    assert_nil place.coords
    assert_equal '300387516', place.place_type_id
    assert_equal 'hierarchy roots', place.place_type_label
  end

  # -- non-preferred place type ---------------------------------------------

  test 'falls back to a non-preferred place type' do
    place = fixture_place('place_non_preferred_type.json')

    assert_equal '2051159', place.id
    assert_equal 'Atlanta', place.label
    assert_equal '300008347', place.place_type_id
    assert_equal 'inhabited places', place.place_type_label
    assert_equal '2000982', place.parent_id
    assert_equal({ latitude: '45', longitude: '-84.1333', combined: '45,-84.1333' }, place.coords)
  end

  test 'no place type at all gives nil' do
    place = place_with(classified_as: [concept('300387105', 'physical features')])

    assert_nil place.place_type_id
    assert_nil place.place_type_label
  end

  test 'the preferred place type is chosen even when listed after non-preferred ones' do
    place = place_with(classified_as: [type_entry('300008389', 'cities'),
                                       type_entry('300008347', 'inhabited places', preferred: true)])

    assert_equal '300008347', place.place_type_id
    assert_equal 'inhabited places', place.place_type_label
  end

  test 'a place type without an inline label has a nil label but still an id' do
    entry = type_entry('300008347', nil, preferred: true)
    place = place_with(classified_as: [entry])

    assert_equal '300008347', place.place_type_id
    assert_nil place.place_type_label
  end

  # -- id -------------------------------------------------------------------

  test 'id comes from the Identifier entry and tolerates https and trailing data' do
    identifier = { 'type' => 'Identifier', 'id' => 'https://data.getty.edu/vocab/tgn/7013445' }

    assert_equal '7013445', place_with(identified_by: [identifier]).id
  end

  test 'id falls back to the document id when there is no Identifier entry' do
    assert_equal '7013534', place_with(id: 'https://data.getty.edu/vocab/tgn/7013534').id
  end

  # -- label precedence -----------------------------------------------------

  test 'label prefers English over no-language, pinyin and other languages' do
    place = place_with_names(term('Other', language: OTHER_LANGUAGE, preferred: :attributed_by),
                             term('Pinyin', language: PINYIN, preferred: :attributed_by),
                             term('Plain'),
                             term('English', language: ENGLISH, preferred: :attributed_by))

    assert_equal 'English', place.label
  end

  test 'label prefers no-language over pinyin and other languages' do
    place = place_with_names(term('Other', language: OTHER_LANGUAGE, preferred: :attributed_by),
                             term('Pinyin', language: PINYIN, preferred: :attributed_by),
                             term('Plain'))

    assert_equal 'Plain', place.label
  end

  test 'label prefers pinyin over other languages' do
    place = place_with_names(term('Other', language: OTHER_LANGUAGE, preferred: :attributed_by),
                             term('Pinyin', language: PINYIN, preferred: :attributed_by))

    assert_equal 'Pinyin', place.label
  end

  test 'label falls back to the first available preferred term' do
    place = place_with_names(term('First', language: OTHER_LANGUAGE),
                             term('Second', language: '300388999'))

    assert_equal 'First', place.label
  end

  test 'label ignores names that are not preferred terms' do
    place = place_with_names(term('Variant', preferred: nil), term('Real'))

    assert_equal 'Real', place.label
    assert_nil place_with_names(term('Variant', preferred: nil)).label
  end

  test 'label accepts the preferred-term marker as a single hash or a list' do
    listed = term('Listed', preferred: nil).merge(
      'attributed_by' => [{ 'assigned' => [concept(Vocab::PREFERRED_TERM)] }]
    )

    assert_equal 'Listed', place_with_names(listed).label
  end

  test 'label ignores blank and dash placeholders' do
    place = place_with_names(term('-', language: ENGLISH, preferred: :attributed_by),
                             term('   ', preferred: :classified_as),
                             term(nil, language: PINYIN, preferred: :attributed_by),
                             term(' Kept ', language: OTHER_LANGUAGE, preferred: :attributed_by))

    assert_equal 'Kept', place.label
  end

  test 'label is nil when nothing usable exists' do
    place = place_with_names(term('-'), term(''), term(42))

    assert_nil place.label
    assert_nil place_with_names.label
  end

  # -- coords ---------------------------------------------------------------

  test 'WKT is longitude then latitude, kept as the exact strings' do
    coords = place_with(defined_by: 'POINT(-0.5 47.333)').coords

    assert_equal({ latitude: '47.333', longitude: '-0.5', combined: '47.333,-0.5' }, coords)
  end

  test 'a bare leading dot gets a leading zero like the legacy code' do
    coords = place_with(defined_by: 'POINT(.5 -.25)').coords

    assert_equal({ latitude: '-0.25', longitude: '0.5', combined: '-0.25,0.5' }, coords)
    assert_equal '-0.5', place_with(defined_by: 'POINT(-.5 1)').coords[:longitude]
  end

  test 'integers and surrounding whitespace are accepted' do
    coords = place_with(defined_by: ' POINT ( 10  -20 ) ').coords

    assert_equal({ latitude: '-20', longitude: '10', combined: '-20,10' }, coords)
  end

  test 'unparseable or absent coordinates give nil' do
    ['', 'POINT EMPTY', 'POINT(1)', 'POINT(a b)', 'LINESTRING(1 2, 3 4)', 'POINT(1 2 3)', nil, 12, {}].each do |value|
      assert_nil place_with(defined_by: value).coords, "defined_by #{value.inspect} should give nil"
    end
  end

  test 'coords hash values are strings and not shared between calls' do
    place = place_with(defined_by: 'POINT(1.5 2.5)')
    first = place.coords

    assert(first.values.all?(String))
    first[:latitude] << 'x'

    assert_equal '2.5', place.coords[:latitude]
  end

  # -- parent ---------------------------------------------------------------

  test 'preferred parent wins over an earlier non-preferred part_of entry' do
    place = place_with(part_of: [parent_entry('111'), parent_entry('222', preferred: true)])

    assert_equal '222', place.parent_id
  end

  test 'without a preferred parent the first part_of entry is used' do
    place = place_with(part_of: [parent_entry('111'), parent_entry('222')])

    assert_equal '111', place.parent_id
  end

  test 'part_of as a single hash is tolerated' do
    assert_equal '333', place_with(part_of: parent_entry('333', preferred: true)).parent_id
  end

  test 'a parent whose id is not a TGN id gives nil' do
    odd = { 'id' => Vocab.aat_uri('300000000'), 'classified_as' => [concept(Vocab::PREFERRED_PARENT)] }

    assert_nil place_with(part_of: [odd]).parent_id
  end

  # -- World root ------------------------------------------------------------

  test 'the TGN root is the world root' do
    assert_predicate fixture_place('place_no_parent.json'), :world_root?
  end

  test 'ordinary places are not the world root' do
    %w[place_7013534.json place_7002066.json place_non_preferred_type.json].each do |name|
      refute_predicate fixture_place(name), :world_root?, name
    end
  end

  test 'the world facet alone marks the root' do
    assert_predicate place_with(classified_as: [concept(Vocab::WORLD_FACET, 'facets')]), :world_root?
  end

  test 'the hierarchy root place type alone marks the root' do
    type = concept(Vocab::HIERARCHY_ROOT, 'hierarchy roots').merge('classified_as' => [concept(Vocab::PLACE_TYPES)])

    assert_predicate place_with(classified_as: [type]), :world_root?
  end

  test 'a document without classification is not the world root' do
    refute_predicate place_with, :world_root?
    refute_predicate place_with(classified_as: 'junk'), :world_root?
  end
end
