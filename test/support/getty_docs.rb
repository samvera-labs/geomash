# frozen_string_literal: true

require 'json'

# Builders for Getty documents and SPARQL answers used by the unit tests.
# They produce the same shapes the real service returns (see fixtures/getty).
module GettyDocs
  AAT = 'http://vocab.getty.edu/aat/'
  TGN = 'http://vocab.getty.edu/tgn/'
  PLACE_URL = "#{Geomash::Getty::TGN_URL}/%s".freeze
  SPARQL_URL = Geomash::Getty::SPARQL_URL

  # A Linked Art place document.
  #   types:  [[aat_id, label], ...]; the first is preferred unless +preferred+ is given
  #   parent: TGN id of the preferred parent (nil for none); +other_parents+ are non-preferred
  def place_doc(id:, label: nil, types: [], preferred: types.first&.first, parent: nil, other_parents: [],
                point: nil)
    doc = { 'id' => format(PLACE_URL, id), 'type' => 'Place',
            'classified_as' => types.map { |aat, name| type_entry(aat, name, aat == preferred) },
            'identified_by' => [{ 'type' => 'Identifier', 'id' => "#{TGN}#{id}" }] }
    doc['identified_by'] << name_entry(label) if label
    doc['defined_by'] = point if point
    parents = [parent && parent_entry(parent, preferred: true)] + other_parents.map { |pid| parent_entry(pid) }
    doc['part_of'] = parents.compact unless parents.compact.empty?
    doc
  end

  def type_entry(aat, name, preferred)
    entry = { 'id' => "#{AAT}#{aat}", '_label' => name, 'type' => 'Type',
              'classified_as' => [{ 'id' => "#{AAT}300435109", 'type' => 'Type' }] }
    if preferred
      entry['attributed_by'] = [{ 'type' => 'AttributeAssignment',
                                  'assigned' => [{ 'id' => "#{AAT}300460407", 'type' => 'Type' }] }]
    end
    entry
  end

  def name_entry(content)
    { 'type' => 'Name', 'content' => content,
      'classified_as' => [{ 'id' => "#{AAT}300404670", 'type' => 'Type' }] }
  end

  def parent_entry(id, preferred: false)
    entry = { 'id' => "#{TGN}#{id}", 'type' => 'Place' }
    entry['classified_as'] = [{ 'id' => "#{AAT}300449152", 'type' => 'Type' }] if preferred
    entry
  end

  # One SPARQL result row of Sparql.ancestors_query. +lang+ tags the label;
  # +label_en+ is the (optional) preferred English name column.
  def ancestor_row(id, label, type, parent = nil, lang: nil, label_en: nil)
    row = { 'ancestor' => { 'type' => 'uri', 'value' => "#{TGN}#{id}" },
            'type' => { 'type' => 'uri', 'value' => "#{AAT}#{type}" } }
    if label
      row['label'] = { 'type' => 'literal', 'value' => label }
      row['label']['xml:lang'] = lang if lang
    end
    row['label_en'] = { 'type' => 'literal', 'value' => label_en } if label_en
    row['parent'] = { 'type' => 'uri', 'value' => "#{TGN}#{parent}" } if parent
    row
  end

  def sparql_answer(*rows)
    JSON.generate('head' => { 'vars' => %w[ancestor label label_en type parent] }, 'results' => { 'bindings' => rows })
  end

  def stub_place_doc(doc_or_id, doc = nil)
    id = doc ? doc_or_id : doc_or_id['identified_by'].first['id'][/\d+\z/]
    stub_request(:get, format(PLACE_URL, id))
      .to_return(status: 200, body: JSON.generate(doc || doc_or_id))
  end

  def stub_ancestors(*rows)
    stub_request(:post, SPARQL_URL).to_return(status: 200, body: sparql_answer(*rows))
  end

  def place_for(**attributes)
    Geomash::Getty::LinkedArtPlace.new(place_doc(**attributes))
  end

  def assert_place_requested(id, times: 1)
    assert_requested :get, format(PLACE_URL, id), times: times
  end

  def assert_place_not_requested(id)
    assert_not_requested :get, format(PLACE_URL, id)
  end
end
