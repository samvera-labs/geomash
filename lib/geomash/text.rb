# frozen_string_literal: true

module Geomash
  # Text helpers used when comparing place names.
  module Text
    # Characters that Unicode NFKD does not decompose into a base letter plus
    # combining marks (or decomposes into something unwanted, such as a space
    # plus a mark), mapped to their ASCII spelling.
    FOLD_TABLE = {
      'ß' => 'ss', 'ẞ' => 'SS',
      'Æ' => 'AE', 'æ' => 'ae',
      'Ø' => 'O', 'ø' => 'o',
      'Đ' => 'D', 'đ' => 'd',
      'Ð' => 'D', 'ð' => 'd',
      'Ł' => 'L', 'ł' => 'l',
      'Ħ' => 'H', 'ħ' => 'h',
      'Ŧ' => 'T', 'ŧ' => 't',
      'ĸ' => 'k',
      # Deliberately not stringex 2.8.6, which has the case swapped (Ŋ -> "ng", ŋ -> "NG").
      'Ŋ' => 'Ng', 'ŋ' => 'ng',
      'Ʒ' => 'ZH', 'ʒ' => 'zh',
      'ẚ' => 'a',
      '⁄' => '/',
      'Ŀ' => 'L', 'ŀ' => 'l',
      'Œ' => 'OE', 'œ' => 'oe',
      'Þ' => 'Th', 'þ' => 'th',
      'ı' => 'i',
      # Apostrophes, Arabic romanization half-rings, primes, spacing accents.
      '‘' => "'", '’' => "'", '‚' => "'", '‛' => "'", 'ʻ' => "'", 'ʼ' => "'", 'ʹ' => "'",
      'ʽ' => "'", 'ʾ' => "'", 'ʿ' => "'", 'ˈ' => "'", '′' => "'", '´' => "'",
      '“' => '"', '”' => '"', '„' => '"', '‟' => '"', 'ʺ' => '"', '″' => '"', '¨' => '"',
      '‐' => '-', '‑' => '-', '‒' => '-', '–' => '-', '—' => '-', '―' => '-', '¯' => '-',
      '¸' => ',', 'ˆ' => '^', '˜' => '~',
      '…' => '...',
      # Invisible characters. Zero-width (non-)joiners are kept because they
      # carry meaning in Persian and Indic text.
      "\u00AD" => '', "\u200B" => '', "\u2060" => '', "\uFEFF" => ''
    }.freeze

    NON_ASCII = /[^\x00-\x7F]/
    LATIN_MARKS = /(?<=\p{Latin})[\u0300-\u036F]+/
    LATIN_MIDDLE_DOT = /(?<=[lL])\u00B7/

    # Folds accents and typographic punctuation of Latin-script text to ASCII.
    # Everything else (CJK, Cyrillic, Greek, Hangul, kana, Thai, Devanagari,
    # ...) is left unchanged apart from NFC normalization, and never replaced
    # by a placeholder. Combining marks are removed only after a Latin base
    # letter, so Greek tonos, kana dakuten and similar marks survive. nil
    # gives "".
    def self.ascii(string)
      folded = string.to_s.unicode_normalize(:nfc).gsub(NON_ASCII) { |char| fold_char(char) }
      folded.gsub(LATIN_MARKS, '').gsub(LATIN_MIDDLE_DOT, '')
    end

    # Table entry, else the NFKD form (Latin combining marks dropped, table
    # applied again to the pieces) when it starts with a Latin letter or is
    # plain ASCII (Unicode spaces, digit variants, fractions), else the
    # character itself.
    def self.fold_char(char)
      FOLD_TABLE.fetch(char) do
        decomposed = char.unicode_normalize(:nfkd).delete("\u0300-\u036F")
        folded = decomposed.gsub(NON_ASCII) { |piece| FOLD_TABLE.fetch(piece, piece) }
        folded.ascii_only? || decomposed.match?(/\A\p{Latin}/) ? folded : char
      end
    end
    private_class_method :fold_char
  end
end
