# frozen_string_literal: true

require 'test_helper'
require 'digest'

class ConstantsTest < ActiveSupport::TestCase
  # SHA-256 of Marshal.dump, computed on the pre-refactor constants. Any change
  # to keys, values, value classes or ordering changes the digest.
  DIGESTS = {
    STATE_ABBR: 'd78f673d1e7c3297e71c0e2f58d15284eed8d641d459928156d81b35b13a36d2',
    JUNK_TERMS: '8b6cd82e4c3edf8e5ec49623289186300429d1f889f9ebd14929108fcc95339f',
    COUNTRY_TGN_LOOKUP: '1774b2815d23ede41500c245fee3a4c4e78d0cb265ae5f4da5c29e7165fdc5e6',
    STATE_TOWN_TGN_IDS: '77daae6e7a787464620a1e72464d078c0c0f15c7320feda9f3de3db2310cde64'
  }.freeze

  DIGESTS.each do |name, digest|
    define_method("test_#{name.to_s.downcase}_is_unchanged") do
      assert_equal digest, Digest::SHA256.hexdigest(Marshal.dump(Geomash::Constants.const_get(name)))
    end

    define_method("test_#{name.to_s.downcase}_is_deeply_frozen") do
      assert_empty unfrozen_paths(Geomash::Constants.const_get(name), name.to_s)
    end
  end

  def test_constants_is_a_module
    assert_instance_of Module, Geomash::Constants
  end

  private

  # Paths of every unfrozen Hash/Array/String/Regexp reachable from +object+.
  def unfrozen_paths(object, path)
    found = object.frozen? ? [] : [path]
    case object
    when Hash
      object.each do |key, value|
        found += unfrozen_paths(key, "#{path} key #{key.inspect}")
        found += unfrozen_paths(value, "#{path}[#{key.inspect}]")
      end
    when Array
      object.each_with_index { |value, index| found += unfrozen_paths(value, "#{path}[#{index}]") }
    end
    found
  end
end
