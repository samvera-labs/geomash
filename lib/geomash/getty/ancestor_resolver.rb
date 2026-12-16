# frozen_string_literal: true

module Geomash
  module Getty
    # One place above another in the TGN hierarchy.
    Ancestor = Struct.new(:id, :label, :place_type_id, keyword_init: true)

    # Finds the ancestors of a place, nearest first, along the preferred
    # parent chain only.
    #
    # Primary path: one SPARQL request returns every ancestor with its label,
    # place types and parents. The answer cannot say which parent or place
    # type is the preferred one, so the chain is climbed from the place's own
    # preferred parent. A node is ambiguous when its rows show more than one
    # parent, or more than one place type that maps to a hier_geo key and the
    # keys differ; for those the node's own place document decides (its
    # preferred parent and preferred type). A mapped type next to an unmapped
    # one is not ambiguous (the mapped type is taken), nor are same-key
    # duplicates. A node typed as the World facet or the hierarchy root ends
    # the chain and is not returned: it never contributes to hier_geo.
    #
    # An id the rows know nothing about (the answer omits places without a
    # matching place type) is resolved from its own place document instead of
    # ending the chain. An answer as long as the row limit may have been cut
    # short and is not used.
    #
    # Fallback path: when the SPARQL request is unavailable, is cut short, or
    # answers with nothing for a place that has a parent, part_of is walked
    # upward one document at a time (each fetch cached by the Client).
    #
    # Both paths stop at a repeated id and after MAX_DEPTH ancestors. An
    # ancestor without any usable label is skipped (and logged generically).
    # Getty::UnavailableError from a document fetch is not rescued here: a
    # partial hierarchy must not be reported as a complete one.
    class AncestorResolver
      MAX_DEPTH = 12

      ENGLISH_TAG = /\Aen(-|\z)/i
      private_constant :ENGLISH_TAG

      # What SPARQL rows say about one ancestor.
      Node = Struct.new(:english, :labels, :types, :parents)
      # The decision for one step of the climb: nil label means "no usable label".
      Step = Struct.new(:label, :place_type_id, :parent_id)
      private_constant :Node, :Step

      # @param place [LinkedArtPlace]
      # @return [Array<Ancestor>] nearest first
      def self.call(place)
        new(place).call
      end

      def initialize(place)
        @place = place
        @documents = {} # per call, so nothing is shared between lookups
      end

      def call
        return [] unless @place.parent_id

        nodes = sparql_nodes
        nodes ? climb { |id| row_step(id, nodes[id]) } : climb { |id| document_step(id) }
      end

      private

      # -- the climb, shared by both paths -----------------------------------

      def climb
        ancestors = []
        seen = Set.new([@place.id].compact)
        current = @place.parent_id

        MAX_DEPTH.times do
          break unless current && seen.add?(current)

          step = yield(current)
          break unless step

          ancestors << ancestor(current, step) if usable?(step)
          current = step.parent_id
        end
        ancestors
      end

      def usable?(step)
        return true if step.label

        Geomash.logger&.warn('Getty ancestor skipped: no label')
        false
      end

      def ancestor(id, step)
        Ancestor.new(id: id, label: step.label, place_type_id: step.place_type_id)
      end

      # -- primary path: SPARQL rows -------------------------------------------

      # @return [Hash{String => Node}, nil] nil when the fallback should be used
      def sparql_nodes
        return unless @place.id

        bindings = Client.sparql(Sparql.ancestors_query(@place.id)).dig('results', 'bindings')
        return unless bindings.is_a?(Array)

        return if bindings.size >= Sparql::ANCESTOR_ROW_LIMIT # possibly cut short

        nodes = nodes_from(bindings)
        # No usable row, or none for the place's own parent (an answer cut
        # short): the rows cannot start the climb.
        nodes if nodes.key?(@place.parent_id)
      rescue UnavailableError
        nil
      end

      def nodes_from(bindings)
        bindings.each_with_object({}) do |row, nodes|
          next unless row.is_a?(Hash)

          id = Vocab.tgn_id(column_value(row, 'ancestor'))
          next unless id

          add_row(nodes[id] ||= Node.new([], [], [], []), row)
        end
      end

      def add_row(node, row)
        add_unique(node.english, usable_text(row.dig('label_en', 'value')))
        add_unique(node.labels, label_of(row['label']))
        add_unique(node.types, Vocab.aat_id(column_value(row, 'type')))
        add_unique(node.parents, Vocab.tgn_id(column_value(row, 'parent')))
      end

      def add_unique(list, value)
        list << value if value && !list.include?(value)
      end

      def column_value(row, column)
        value = row[column]
        value.is_a?(Hash) ? value['value'] : value
      end

      def label_of(binding)
        return unless binding.is_a?(Hash)

        text = usable_text(binding['value'])
        [text, binding['xml:lang'].to_s] if text
      end

      def usable_text(value)
        text = value.to_s.strip
        text unless text.empty? || text == '-'
      end

      # An id without rows is read from its own document (nil, the end of the
      # chain, when Getty has none). The World facet and the hierarchy root
      # do have rows and end the chain.
      def row_step(id, node)
        return document_step(id) if node.nil?
        return if top_of_hierarchy?(node)

        label = row_label(node) || document(id)&.label
        return document_decision(id, node, label) if ambiguous?(node, label)

        Step.new(label, mapped_or_first_type(node, label), node.parents.first)
      end

      # The preferred English name, then (as LinkedArtPlace#label does)
      # English-tagged, untagged, pinyin and finally the first other label.
      def row_label(node)
        node.english.first || best_label(node.labels)
      end

      def best_label(labels)
        best = labels.each_with_index.min_by { |(_text, language), index| [language_rank(language), index] }
        best&.first&.first
      end

      def language_rank(language)
        if ENGLISH_TAG.match?(language) then 0
        elsif language.empty? then 1
        elsif language.downcase.include?('pinyin') then 2
        else 3
        end
      end

      def top_of_hierarchy?(node)
        node.types.any? { |type| Vocab.top_type?(type) }
      end

      # Only distinct mapped keys are ambiguous: same-key duplicates and
      # unmapped types next to a mapped one are not.
      def ambiguous?(node, label)
        node.parents.length > 1 || node.types.filter_map { |type| Vocab.hier_key(type, label) }.uniq.length > 1
      end

      def mapped_or_first_type(node, label)
        node.types.find { |type| Vocab.hier_key(type, label) } || node.types.first
      end

      # The node's own document knows its preferred parent and place type. If
      # Getty has no such document the chain ends here, with the best guess
      # from the rows for the node itself.
      def document_decision(id, node, label)
        place = document(id)
        return Step.new(label, mapped_or_first_type(node, label), nil) unless place

        Step.new(label, place.place_type_id, place.parent_id)
      end

      # -- fallback path: part_of documents ------------------------------------------

      def document_step(id)
        place = document(id)
        return if place.nil? || place.world_root?

        Step.new(place.label, place.place_type_id, place.parent_id)
      end

      # The ancestor's place document, nil when Getty does not have it.
      def document(id)
        return @documents[id] if @documents.key?(id)

        @documents[id] = LinkedArtPlace.new(Client.get_place(id))
      rescue NotFoundError
        @documents[id] = nil
      end
    end
  end
end
