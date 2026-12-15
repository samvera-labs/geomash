# frozen_string_literal: true

module Geomash
  module Getty
    # Builds the SPARQL query strings sent to Getty's endpoint. Pure: this
    # module never makes a request (see Getty::Client for that).
    #
    # How Getty's data is shaped, and why the queries look as they do, is in
    # docs/superpowers/notes/getty-sparql-data.md.
    #
    # Every value that is not a digit-validated id enters a query through
    # {.literal} (directly or via {.exact_label_filter}).
    module Sparql
      PREFIXES = <<~SPARQL
        PREFIX crm: <http://www.cidoc-crm.org/cidoc-crm/>
        PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
        PREFIX tgn: <http://vocab.getty.edu/tgn/>
        PREFIX aat: <http://vocab.getty.edu/aat/>
      SPARQL

      VARIABLE_NAME = /\A[a-z_][a-z0-9_]*\z/i
      LITERAL_SPECIALS = /[\\"\u0000-\u001F\u007F]/
      NAMED_ESCAPES = {
        '\\' => '\\\\', '"' => '\\"', "\n" => '\\n', "\r" => '\\r', "\t" => '\\t'
      }.freeze

      # Upper bounds that keep a runaway query small.
      ANCESTOR_ROW_LIMIT = 500
      SEARCH_ROW_LIMIT = 5
      MAX_PATH_DEPTH = 5
      private_constant :VARIABLE_NAME, :LITERAL_SPECIALS, :NAMED_ESCAPES, :SEARCH_ROW_LIMIT, :MAX_PATH_DEPTH

      module_function

      # A double-quoted SPARQL string literal for +string+ (nil is treated as
      # empty). Escapes backslash, double quote, newline, carriage return and
      # tab; any other control character becomes a +\uXXXX+ escape. Single
      # quotes need no escaping inside double quotes.
      def literal(string)
        escaped = string.to_s.scrub.gsub(LITERAL_SPECIALS) do |char|
          NAMED_ESCAPES.fetch(char) { format('\\u%04X', char.ord) }
        end
        %("#{escaped}")
      end

      # Case-insensitive exact match of +?var+ against +text+. Deliberately
      # not a regex, so +.+, +(+ or +*+ in +text+ are plain characters.
      def exact_label_filter(var, text)
        name = var.to_s
        raise ArgumentError, "invalid SPARQL variable name: #{name.inspect}" unless VARIABLE_NAME.match?(name)

        "FILTER(LCASE(STR(?#{name})) = #{literal(text.to_s.downcase)})"
      end

      # Every ancestor of a place, one row per (ancestor, place type, parent).
      #
      # Columns: +?ancestor+ (TGN IRI), +?label+ (its +rdfs:label+), +?label_en+
      # (its preferred English name, unbound when there is none), +?type+ (AAT
      # IRI of one of its place types) and +?parent+ (one of its immediate
      # parents, unbound at the top of the tree). An ancestor can appear in
      # several rows, and the data does not say which place type is preferred,
      # so callers choose.
      def ancestors_query(tgn_id)
        id = numeric_id!(tgn_id, 'TGN id')
        <<~SPARQL
          #{PREFIXES}SELECT ?ancestor ?label ?label_en ?type ?parent WHERE {
            tgn:#{id} crm:P89_falls_within+ ?ancestor .
            ?ancestor rdfs:label ?label ;
                      crm:P2_has_type ?type .
            ?type crm:P2_has_type aat:#{Vocab::PLACE_TYPES} .
            OPTIONAL { ?ancestor crm:P89_falls_within ?parent }
            OPTIONAL {
              ?ancestor crm:P1_is_identified_by ?name .
              ?name crm:P72_has_language aat:#{Vocab::ENGLISH} ;
                    crm:P140i_was_attributed_by ?assignment ;
                    crm:P190_has_symbolic_content ?label_en
            }
          } LIMIT #{ANCESTOR_ROW_LIMIT}
        SPARQL
      end

      # Finds TGN ids of places whose label equals +label+ (case-insensitive,
      # exact), that have one of the AAT place types +type_ids+ and that fall
      # within every TGN place in +within+. Column: +?id+.
      #
      # Pass the narrowest +within+ known: a country-wide search can take tens
      # of seconds. +max_depth+ (1 to 5) limits the walk to that many parent
      # steps. +preferred_label_only: false+ also matches alternate names.
      def place_search_query(label:, type_ids:, within: [], preferred_label_only: true, max_depth: nil)
        types = numeric_ids!(type_ids, 'place type id')
        raise ArgumentError, 'at least one place type id is required' if types.empty?

        ancestors = numeric_ids!(within, 'ancestor TGN id')
        lines = [label_pattern(preferred_label_only),
                 '?place crm:P190_has_symbolic_content ?id ;',
                 '       crm:P2_has_type ?type .',
                 *ancestors.map { |a| "?place #{within_path(max_depth)} tgn:#{a} ." },
                 "FILTER(?type IN (#{types.map { |t| "aat:#{t}" }.join(', ')}))",
                 exact_label_filter(:l, label)]
        "#{PREFIXES}SELECT DISTINCT ?id WHERE {\n#{lines.map { |l| "  #{l}\n" }.join}} LIMIT #{SEARCH_ROW_LIMIT}\n"
      end

      def label_pattern(preferred_label_only)
        return '?place rdfs:label ?l .' if preferred_label_only

        '?place crm:P1_is_identified_by ?name . ?name crm:P190_has_symbolic_content ?l .'
      end

      # The property path from a place up to an ancestor: any number of steps,
      # or (for +max_depth+) exactly one up to +max_depth+ steps.
      def within_path(max_depth)
        return 'crm:P89_falls_within+' if max_depth.nil?
        unless max_depth.is_a?(Integer) && max_depth.between?(1, MAX_PATH_DEPTH)
          raise ArgumentError, "max_depth must be an integer from 1 to #{MAX_PATH_DEPTH}"
        end

        paths = (1..max_depth).map { |steps| Array.new(steps, 'crm:P89_falls_within').join('/') }
        max_depth == 1 ? paths.first : "(#{paths.join(' | ')})"
      end

      def numeric_ids!(ids, what)
        Array(ids).map { |id| numeric_id!(id, what) }
      end

      def numeric_id!(value, what)
        text = value.to_s
        raise ArgumentError, "#{what} must be all digits" unless Vocab.numeric_id?(text)

        text
      end

      private_class_method :label_pattern, :within_path, :numeric_ids!, :numeric_id!
    end
  end
end
