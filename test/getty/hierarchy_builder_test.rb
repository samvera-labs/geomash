# frozen_string_literal: true

require 'test_helper'
require 'json'

class GettyHierarchyBuilderTest < ActiveSupport::TestCase
  include GettyDocs

  Builder = Geomash::Getty::HierarchyBuilder
  Ancestor = Geomash::Getty::Ancestor
  Place = Geomash::Getty::LinkedArtPlace

  CITY = '300008347'
  COUNTY = '300000771'
  STATE = '300000776'
  COUNTRY = '300128207'
  CONTINENT = '300128176'

  def fixture_place(name)
    Place.new(JSON.parse(File.read(File.join(GETTY_FIXTURE_DIR, name))))
  end

  def ancestor(label, type, id = label.hash.abs.to_s)
    Ancestor.new(id: id, label: label, place_type_id: type)
  end

  def us_ancestors
    [ancestor('Montmorency', COUNTY), ancestor('Michigan', STATE), ancestor('United States', COUNTRY),
     ancestor('North and Central America', CONTINENT)]
  end

  # A place of an unmapped type, labelled +type_label+ in the document.
  def feature(label, type_label, type: '300132316')
    place_for(id: '1', label: label, types: [[type, type_label]])
  end

  def qualifier_for(type_label, label = 'Somewhere')
    Builder.call(feature(label, type_label), [])[:non_hier_geo][:qualifier]
  end

  # -- hier_geo -----------------------------------------------------------------

  def test_a_city_with_county_state_country_and_continent
    atlanta = place_for(id: '2051159', label: 'Atlanta', types: [[CITY, 'inhabited places']],
                        point: 'POINT(-84.1333 45)')

    assert_equal({ coords: { latitude: '45', longitude: '-84.1333', combined: '45,-84.1333' },
                   hier_geo: { city: 'Atlanta', county: 'Montmorency', state: 'Michigan',
                               country: 'United States', continent: 'North and Central America' },
                   non_hier_geo: nil },
                 Builder.call(atlanta, us_ancestors))
  end

  def test_result_has_exactly_the_three_keys
    result = Builder.call(feature('X', 'lakes'), [])

    assert_equal %i[coords hier_geo non_hier_geo], result.keys.sort
  end

  def test_the_nearest_ancestor_wins_a_repeated_key
    place = place_for(id: '1', label: 'Town', types: [[CITY, 'c']])
    ancestors = [ancestor('Near County', COUNTY), ancestor('Far County', COUNTY)]

    assert_equal({ city: 'Town', county: 'Near County' }, Builder.call(place, ancestors)[:hier_geo])
  end

  def test_the_place_itself_is_not_overridden_by_an_ancestor_of_the_same_key
    place = place_for(id: '1', label: 'Own', types: [[CITY, 'c']])

    assert_equal({ city: 'Own' }, Builder.call(place, [ancestor('Parent City', CITY)])[:hier_geo])
  end

  def test_ancestors_with_unmapped_types_are_ignored
    place = place_for(id: '1', label: 'Town', types: [[CITY, 'c']])
    ancestors = [ancestor('Top of the TGN hierarchy', '300387516'), ancestor('World', '300386699'),
                 ancestor('Mystery', '300000000'), ancestor('Florida', STATE)]

    assert_equal({ city: 'Town', state: 'Florida' }, Builder.call(place, ancestors)[:hier_geo])
  end

  def test_a_mapped_place_type_has_no_non_hier_geo
    assert_nil Builder.call(place_for(id: '1', label: 'Town', types: [[CITY, 'c']]), [])[:non_hier_geo]
  end

  def test_hier_geo_is_nil_not_empty_when_nothing_maps
    result = Builder.call(feature('Blue Pond', 'lakes'), [])

    assert_nil result[:hier_geo]
    assert_equal({ value: 'Blue Pond', qualifier: 'lake' }, result[:non_hier_geo])
  end

  def test_coords_are_nil_when_the_place_has_none
    assert_nil Builder.call(feature('X', 'lakes'), [])[:coords]
  end

  # -- Cape Canaveral (real document) -------------------------------------------------

  def test_cape_canaveral
    ancestors = [ancestor('Brevard', COUNTY), ancestor('Florida', STATE), ancestor('United States', COUNTRY),
                 ancestor('North and Central America', CONTINENT)]

    result = Builder.call(fixture_place('place_7013534.json'), ancestors)

    assert_equal({ value: 'Canaveral, Cape', qualifier: nil }, result[:non_hier_geo])
    assert_equal({ latitude: '28.45', longitude: '-80.5333', combined: '28.45,-80.5333' }, result[:coords])
    assert_equal({ county: 'Brevard', state: 'Florida', country: 'United States',
                   continent: 'North and Central America' }, result[:hier_geo])
  end

  # -- qualifiers ---------------------------------------------------------------------------

  def test_trailing_parenthetical_is_removed_and_the_label_singularized
    assert_equal 'bay', qualifier_for('bays (bodies of water)')
  end

  def test_legacy_singularizing_edge_cases
    { 'caves' => 'cave', 'coves' => 'cove', 'reserves' => 'reserve', 'isthmuses' => 'isthmus',
      'rioni' => 'rione', 'quartieri' => 'quartiere', 'sestieri' => 'sestiere' }.each do |plural, singular|
      assert_equal singular, qualifier_for(plural), plural
    end
  end

  def test_other_plurals_are_singularized
    { 'lakes' => 'lake', 'cemeteries' => 'cemetery', 'beaches' => 'beach',
      'glaciers' => 'glacier' }.each do |plural, singular|
      assert_equal singular, qualifier_for(plural), plural
    end
  end

  def test_a_label_not_ending_in_s_is_kept
    assert_equal 'tundra', qualifier_for('tundra')
  end

  def test_the_qualifier_is_nil_when_the_value_already_contains_it
    assert_nil qualifier_for('harbors', 'Boston Harbor')
    assert_nil qualifier_for('harbors', 'BOSTON HARBOR')
  end

  def test_the_qualifier_is_nil_when_the_value_names_the_plural_type_at_either_end
    assert_nil qualifier_for('islands', 'Boston Harbor Islands')
    assert_nil qualifier_for('lakes', 'Lake Michigan')
  end

  def test_a_type_that_only_appears_inside_another_word_is_kept
    assert_equal 'cave', qualifier_for('caves', 'Smoke Hole Caverns')
  end

  def test_an_inverted_label_keeps_the_qualifier
    assert_equal 'isthmus', qualifier_for('isthmus', 'Suez, Isthmus of')
  end

  def test_the_qualifier_is_nil_without_a_type_label
    document = place_doc(id: '1', label: 'Odd', types: [%w[300000000 things]])
    document['classified_as'].each { |type| type.delete('_label') }
    place = Place.new(document)

    assert_equal({ value: 'Odd', qualifier: nil }, Builder.call(place, [])[:non_hier_geo])
  end

  def test_a_place_without_any_type_is_non_hierarchical_without_a_qualifier
    place = place_for(id: '1', label: 'Typeless')

    result = Builder.call(place, [ancestor('Florida', STATE)])

    assert_equal({ value: 'Typeless', qualifier: nil }, result[:non_hier_geo])
    assert_equal({ state: 'Florida' }, result[:hier_geo])
  end

  # -- District of Columbia ---------------------------------------------------------------------

  def test_the_district_of_columbia_is_a_state
    place = place_for(id: '1', label: 'District of Columbia', types: [['300387081', 'national districts']])

    assert_equal({ state: 'District of Columbia' }, Builder.call(place, [])[:hier_geo])
  end

  def test_another_national_district_is_a_territory
    place = place_for(id: '1', label: 'Federal Capital Territory', types: [['300387081', 'national districts']])

    assert_equal({ territory: 'Federal Capital Territory' }, Builder.call(place, [])[:hier_geo])
  end

  def test_the_district_of_columbia_as_an_ancestor_is_a_state
    place = place_for(id: '1', label: 'Georgetown', types: [%w[300000745 neighborhoods]])

    assert_equal({ city_section: 'Georgetown', state: 'District of Columbia' },
                 Builder.call(place, [ancestor('District of Columbia', '300387081')])[:hier_geo])
  end

  # -- World --------------------------------------------------------------------------------------

  def test_the_world_root
    assert_equal({ coords: nil, hier_geo: nil, non_hier_geo: { value: 'World', qualifier: nil } },
                 Builder.call(fixture_place('place_no_parent.json'), []))
  end

  # -- missing label -----------------------------------------------------------------------------------

  def test_a_place_without_a_label_contributes_only_its_ancestors_and_coordinates
    place = place_for(id: '1', types: [[CITY, 'c']], point: 'POINT(1 2)')

    result = Builder.call(place, [ancestor('Florida', STATE)])

    assert_equal({ state: 'Florida' }, result[:hier_geo])
    assert_nil result[:non_hier_geo]
    assert_equal({ latitude: '2', longitude: '1', combined: '2,1' }, result[:coords])
  end
end
