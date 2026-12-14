# frozen_string_literal: true

require 'geomash/standardizer/place_names'
require 'geomash/standardizer/dedup'

module Geomash
  # String clean-up and comparison helpers used around the geocoding pipeline.
  class Standardizer
    MAX_TERM_LENGTH = 125

    class << self
      # Take a subject string and look for potential geographic terms.
      #
      # TODO(revisit): this is known to be too aggressive for some inputs (it is
      # the path Geomash.parse takes with parse_term = true, and the behaviour
      # dates from before 0.6.0). It can keep or drop more of a subject than a
      # person would. Do not tune it case by case: collect failing inputs in
      # docs/superpowers/plans/follow-ups.md, then debug and refactor it with
      # characterization tests built from those inputs.
      def parse_for_geographic_term(term)
        # Likely too long to be an address... some fields have junk with an address string...
        return '' if term.length > MAX_TERM_LENGTH

        words = term.split(/[,\-(>]|&gt;/).reject(&:empty?).map { |part| part.gsub(/[^\w\s]/, '').strip }
        return +'' unless PlaceNames.any?(words)

        if term.include?('--')
          geographic_part_of_lcsh(term)
        elsif term.include?(' - ')
          geographic_part_of_dashed(term)
        else
          unparenthesize(term).gsub(' &gt;', ',').gsub(' >', ',')
        end
      end

      # Make a string in a standard format.
      def standardize_geographic_term(geo_term)
        geo_term = remove_junk_terms(geo_term).gsub(/^[.,]+/, '').strip

        # Four dashes are left over from removing a junk term; ">" and ";" separate places.
        geo_term = geo_term.gsub('----', '--').gsub('&gt;', ',').tr('>;', ',,')

        # Terms in parenthesis will cause some geographic parsers to freak out. Switch to commas instead.
        if geo_term.match?(/[()]+/)
          # Attempt to fix address if something like (word); otherwise the data returned is likely unreliable.
          return nil unless geo_term.match?(/ \(+.*\)+/)

          geo_term = geo_term.gsub(/ *\((?=[\S ]*\))/, ', ').delete(')')
        end

        geo_term.split(',').map(&:strip).select(&:present?).join(', ').squeeze(',')
      end

      # Attempt to dedup a list of geographic areas.
      # The aggressive flag removes less specific matches. IE. ['Hanoi, Vietnam' and 'Vietnam'] would return
      # just ['Hanoi, Vietnam'].
      def dedup_geo(geo_list, aggressive = false) # rubocop:disable Style/OptionalBooleanParameter
        Dedup.call(geo_list, aggressive)
      end

      # True when the original string should be kept because the parsed/standardized
      # hash cannot fully replace it.
      def parsed_and_original_check(geo_hash) # rubocop:disable Naming/PredicateMethod
        return true if geo_hash[:street_part].present? || geo_hash[:coords].present?

        term = geo_hash[:standardized_term]
        return true if detailed_term?(term, geo_hash)
        return false if geo_hash[:country_part] == 'United States'

        names_missing_from_term?(term, geo_hash)
      end

      # Take LCSH subjects and make them standard.
      def lcshize(value)
        value = value.slice(0..-2) if removable_final_period?(value)

        value = value.gsub(/-\s-/, '--')    # "- -" is a split dash
                     .gsub(/[—–]/, '--')    # "em" and "en" dashes
                     .gsub(' - ', '--')
                     .gsub(/\s+--/, '--')   # white space around "--"
                     .gsub(/--\s+/, '--')

        # Ensure first word is capitalized
        value[0] = value[0].capitalize[0] unless value.empty?

        strip_value(value)
      end

      # Kept for existing callers; see #lcshize.
      def LCSHize(value) # rubocop:disable Naming/MethodName
        lcshize(value)
      end

      def strip_value(value)
        return if value.blank?

        value = value.to_i.to_s if value.is_a?(Integer) || value.is_a?(Float)

        # Make sure it is all UTF-8 and not character encodings or HTML tags and remove any carriage returns
        utf8_encode(value)
      end

      # TODO: Better name for this. Should be part of an overall helper gem.
      #
      # Returns plain text, not HTML: real tags and script/style content are
      # dropped and entity-encoded markup (&lt;b&gt;) is decoded to the literal
      # characters, so callers must escape the result when rendering it as HTML.
      def utf8_encode(value)
        text = value.to_s.gsub(/\r?\n?\t/, ' ').gsub(/\r?\n/, ' ').gsub(%r{<br\s*/>}, ' ')

        # The HTML5 parser also decodes character references, so no separate entity decoding is needed.
        fragment = Nokogiri::HTML5.fragment(text)
        fragment.css('script, style').remove
        fragment.text.strip
      end

      # Kept for existing callers; see #utf8_encode.
      def utf8Encode(value) # rubocop:disable Naming/MethodName
        utf8_encode(value)
      end

      def try_with_entered_names(geo_hash)
        geo_hash_local = geo_hash.clone
        geo_hash_local[:tgn] = nil

        %i[neighborhood_part city_part state_part].each do |key|
          next if geo_hash_local[key].blank?

          entered = entered_name(geo_hash_local[:standardized_term], geo_hash_local[key])
          geo_hash_local[key] = entered if entered
          return geo_hash_local
        end

        nil
      end

      private

      # "Naroden Etnografski Muzei (Sofia, Bulgaria)--Catalogs" => "Naroden Etnografski Muzei, Sofia, Bulgaria"
      def unparenthesize(text)
        text.tr('(', ',').gsub(' ,', ', ').delete(')')
      end

      # The last part of a "--" separated LCSH subject that names a place wins.
      def geographic_part_of_lcsh(term)
        parts = term.split('--')
        geo_term = +''

        parts.each_with_index do |part, index|
          if PlaceNames.state_or_country_in?(part)
            geo_term = part.match?(/\([^)]+\)/) ? unparenthesize(part) : parts[index..].reverse.join(',')
          elsif PlaceNames.abbreviation_in?(part)
            geo_term = part
          end
        end

        geo_term
      end

      # "Stores (retail trade) - Palmer, Mass": the last " - " part that names a place wins.
      def geographic_part_of_dashed(term)
        term.split(' - ').reverse_each do |part|
          return part if PlaceNames.state_or_country_in?(part) || PlaceNames.abbreviation_in?(part)
        end

        +''
      end

      def remove_junk_terms(geo_term)
        Geomash::Constants::JUNK_TERMS.reduce(geo_term) { |text, junk| text.gsub(junk, '') }
      end

      # Keep the original string if there are enough parts or if there is a number in the term.
      # Counties can cause the part count to fail, so the word "county" is checked as well.
      def detailed_term?(term, geo_hash)
        parts = term.split(',').length
        return true if parts >= 4 || term.match?(/\d/)
        return true if parts >= 2 && geo_hash[:city_part].blank?

        parts >= 3 && geo_hash[:neighborhood_part].blank? && !geo_hash[:original_term].match?(/[Cc]ounty/)
      end

      # Outside the US, true when neither the city nor the state is in the term.
      def names_missing_from_term?(term, geo_hash)
        city = geo_hash[:city_part]
        state = geo_hash[:state_part]
        return false if city.blank? && state.blank?

        !(contains_name?(term, city) || contains_name?(term, state))
      end

      def contains_name?(term, name)
        name.present? && Geomash::Text.ascii(term).downcase.include?(Geomash::Text.ascii(name).downcase)
      end

      # Remove ending periods ... except when an initial or etc.
      def removable_final_period?(value)
        value.end_with?('.') && value[-2]&.match?(/[^A-Z]/) && !value.end_with?('etc.')
      end

      # The word of the entered string that matches +name+ ignoring case and accents.
      def entered_name(standardized_term, name)
        wanted = Geomash::Text.ascii(name.downcase)
        entered = standardized_term.tr(',', ' ').squish.split.find do |word|
          Geomash::Text.ascii(word.downcase) == wanted
        end
        entered&.strip
      end
    end
  end
end
