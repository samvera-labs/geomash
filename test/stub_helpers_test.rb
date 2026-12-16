# frozen_string_literal: true

require 'test_helper'

class StubHelpersTest < ActiveSupport::TestCase
  BOSTON = { city_part: 'Boston', state_part: 'Massachusetts', country_part: 'United States' }.freeze

  def test_stub_parser_results_answers_every_entry_point_from_the_table
    stub_parser_results('Boston, MA' => BOSTON) do
      %i[parse_mapquest_api parse_bing_api parse_google_api].each do |entry_point|
        assert_equal BOSTON, Geomash::Parser.public_send(entry_point, 'Boston, MA')
        assert_equal({}, Geomash::Parser.public_send(entry_point, 'Unknown'))
      end
    end
  end

  def test_stub_parser_results_returns_copies
    stub_parser_results('Boston, MA' => BOSTON) do
      Geomash::Parser.parse_google_api('Boston, MA')[:city_part] = 'changed'

      assert_equal 'Boston', Geomash::Parser.parse_google_api('Boston, MA')[:city_part]
    end
  end

  def test_stub_parser_providers_per_provider_tables_and_call_log
    stub_parser_providers(google: { 'Boston, MA' => BOSTON }) do |calls|
      assert_equal({}, Geomash::Parser.parse_mapquest_api('Boston, MA', true))
      assert_equal({}, Geomash::Parser.parse_bing_api('Boston, MA'))
      assert_equal BOSTON, Geomash::Parser.parse_google_api('Boston, MA')

      assert_equal [[:mapquest, 'Boston, MA', true], [:bing, 'Boston, MA', false], [:google, 'Boston, MA', false]],
                   calls
    end
  end

  def test_stub_parser_results_restores_the_real_parser
    original = Geomash::Parser.method(:parse_google_api).source_location

    stub_parser_results('Boston, MA' => BOSTON) { |_calls| nil }

    assert_equal original, Geomash::Parser.method(:parse_google_api).source_location
    assert_match(/parser\.rb/, original.first)
  end

  def test_stub_geocoder_matches_on_the_searched_text_only
    stub_geocoder(:google, 'Boston, MA', 'google_boston.json')

    assert_raises(WebMock::NetConnectNotAllowedError, VCR::Errors::UnhandledHTTPRequestError) { Geomash::Parser.parse_google_api('Macedonia') }
  end
end
