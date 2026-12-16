# frozen_string_literal: true

module Geomash
  class Standardizer
    # Removes duplicate (or, when aggressive, less specific) entries from a list of place strings.
    module Dedup
      module_function

      def call(geo_list, aggressive)
        geo_list = geo_list.clone
        words = geo_list.map { |geo_term| base_words(geo_term) }
        words.each_index.flat_map { |index| removals(geo_list, words, index, aggressive) }
             .each { |removal_index| geo_list[removal_index] = nil }
        geo_list.compact
      end

      # The indexes of the later entries that duplicate entry +index+ (or of entry +index+ itself
      # when a later one is more specific).
      def removals(geo_list, words, index, aggressive)
        best = { term: geo_list[index], index: index }
        removed = []

        match_counts(words, index).each_with_index do |count, matched_index|
          next unless duplicate?(count.to_i, words[matched_index], words[index], aggressive)

          if more_specific?(best[:term], geo_list[matched_index])
            removed << best[:index]
            best = { term: geo_list[matched_index], index: matched_index }
          else
            removed << matched_index
          end
        end

        removed
      end

      def base_words(geo_term)
        geo_term = Geomash::Constants::JUNK_TERMS.reduce(geo_term.delete('().,;')) { |text, junk| text.gsub(junk, '') }
        geo_term.squish.split
      end

      # How many of the words of words[index] each later entry contains, by index.
      def match_counts(words, index)
        counts = []

        words[index].each do |word|
          (index + 1).upto(words.size - 1) do |inner_index|
            counts[inner_index] = counts[inner_index].to_i + 1 if words[inner_index].include?(word)
          end
        end

        counts
      end

      def duplicate?(count, candidate_words, words, aggressive)
        return false unless count == candidate_words.size

        candidate_words.size == words.size || (aggressive && candidate_words.size < words.size)
      end

      def more_specific?(current, candidate)
        current.split(',').size < candidate.split(',').size ||
          (current.size + 1 < candidate.size && !candidate.include?('('))
      end
    end
  end
end
