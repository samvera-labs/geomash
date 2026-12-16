# frozen_string_literal: true

require 'json'

# Builders for Getty documents and SPARQL answers used by the unit tests.
# They produce the same shapes the real service returns (see fixtures/getty),
# and take every identifier and URI from Geomash::Getty::Vocab, so a test never
# spells an AAT id or a Getty URL itself.
module GettyDocs
  SPARQL_URL = Geomash::Getty::SPARQL_URL

  # A Linked Art place document.
  #   types:  [[aat_id, label], ...]; the first is preferred unless +preferred+ is given
  #   parent: TGN id of the preferred parent (nil for none); +other_parents+ are non-preferred
  def place_doc(id:, label: nil, types: [], preferred: types.first&.first, parent: nil, other_parents: [],
                point: nil)
    doc = { 'id' => place_url(id), 'type' => 'Place',
            'classified_as' => types.map { |aat, name| type_entry(aat, name, preferred: aat == preferred) },
            'identified_by' => [{ 'type' => 'Identifier', 'id' => vocab.tgn_uri(id) }] }
    doc['identified_by'] << name_entry(label) if label
    doc['defined_by'] = point if point
    parents = [parent && parent_entry(parent, preferred: true)] + other_parents.map { |pid| parent_entry(pid) }
    doc['part_of'] = parents.compact unless parents.compact.empty?
    doc
  end

  def place_url(id)
    vocab.place_url(id)
  end

  # An AAT concept reference, as it appears in classified_as, language, assigned ...
  def concept(aat, label = nil)
    { 'id' => vocab.aat_uri(aat), '_label' => label, 'type' => 'Type' }.compact
  end

  # One of a place's types; +preferred+ marks it with the preferred-place-type assignment.
  def type_entry(aat, name = nil, preferred: false)
    entry = concept(aat, name).merge('classified_as' => [concept(vocab::PLACE_TYPES)])
    if preferred
      entry['attributed_by'] = [{ 'type' => 'AttributeAssignment',
                                  'assigned' => [concept(vocab::PREFERRED_PLACE_TYPE)] }]
    end
    entry
  end

  def name_entry(content)
    { 'type' => 'Name', 'content' => content, 'classified_as' => [concept(vocab::PREFERRED_TERM)] }
  end

  def parent_entry(id, preferred: false)
    entry = { 'id' => vocab.tgn_uri(id), 'type' => 'Place' }
    entry['classified_as'] = [concept(vocab::PREFERRED_PARENT)] if preferred
    entry
  end

  # One SPARQL result row of Sparql.ancestors_query. +lang+ tags the label;
  # +label_en+ is the (optional) preferred English name column.
  def ancestor_row(id, label, type, parent = nil, lang: nil, label_en: nil)
    row = { 'ancestor' => uri_binding(vocab.tgn_uri(id)), 'type' => uri_binding(vocab.aat_uri(type)) }
    if label
      row['label'] = literal_binding(label)
      row['label']['xml:lang'] = lang if lang
    end
    row['label_en'] = literal_binding(label_en) if label_en
    row['parent'] = uri_binding(vocab.tgn_uri(parent)) if parent
    row
  end

  def sparql_answer(*rows)
    JSON.generate('head' => { 'vars' => %w[ancestor label label_en type parent] }, 'results' => { 'bindings' => rows })
  end

  def stub_place_doc(doc_or_id, doc = nil)
    id = doc ? doc_or_id : vocab.tgn_id(doc_or_id['identified_by'].first['id'])
    stub_request(:get, place_url(id))
      .to_return(status: 200, body: JSON.generate(doc || doc_or_id))
  end

  def stub_ancestors(*rows)
    stub_request(:post, SPARQL_URL).to_return(status: 200, body: sparql_answer(*rows))
  end

  def place_for(**attributes)
    Geomash::Getty::LinkedArtPlace.new(place_doc(**attributes))
  end

  def assert_place_requested(id, times: 1)
    assert_requested :get, place_url(id), times: times
  end

  def assert_place_not_requested(id)
    assert_not_requested :get, place_url(id)
  end

  private

  def vocab
    Geomash::Getty::Vocab
  end

  def uri_binding(value)
    { 'type' => 'uri', 'value' => value }
  end

  def literal_binding(value)
    { 'type' => 'literal', 'value' => value }
  end
end
