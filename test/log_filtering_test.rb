# frozen_string_literal: true

require 'test_helper'

# The Combustion test app redacts credentials before anything reaches its log
# (test/internal/config/initializers/filter_parameter_logging.rb). Ethon, the
# libcurl layer under Typhoeus, logs full request URLs through Ethon.logger.
class LogFilteringTest < ActiveSupport::TestCase
  MARKER = 'SECRET-MARKER'
  URL = "http://api.geonames.org/search?username=#{MARKER}&q=x".freeze

  def log_path = Rails.root.join('log/test.log')

  # What the app wrote to its log while the block ran.
  def logged_during
    before = File.size?(log_path).to_i
    yield
    File.open(log_path) { |file| file.seek(before) && file.read }.to_s
  end

  def test_ethon_logs_through_the_app_logger
    assert_same Rails.logger, Ethon.logger
  end

  def test_ethon_request_log_line_does_not_carry_the_credential
    easy = Ethon::Easy.new(url: URL)
    logged = logged_during { Ethon.logger.debug { "ETHON: performed #{easy.log_inspect}" } }

    assert_includes logged, 'api.geonames.org/search?username=[FILTERED]&q=x'
    refute_includes logged, MARKER
  end

  def test_a_stubbed_typhoeus_request_leaves_no_credential_in_the_log
    stub_request(:get, 'http://api.geonames.org/search')
      .with(query: { username: MARKER, q: 'x' }).to_return(status: 200, body: '{}')
    response = nil
    logged = logged_during { response = Typhoeus.get(URL) }

    assert_equal 200, response.code
    refute_includes logged, MARKER
  end

  def test_the_filter_covers_each_credential_geomash_sends
    %w[username key client signature api_key token].each do |name|
      logged = logged_during { Rails.logger.info("GET http://example.test/?#{name}=#{MARKER}&q=x") }

      refute_includes logged, MARKER, "#{name} was logged"
      assert_includes logged, "#{name}=[FILTERED]&q=x"
    end
  end

  def test_other_text_is_logged_unchanged
    assert_includes logged_during { Rails.logger.info('GET http://example.test/?q=monkey&city=Boston') },
                    'GET http://example.test/?q=monkey&city=Boston'
  end

  def test_tagged_logging_still_works_and_non_strings_pass_through
    logged = logged_during do
      Rails.logger.tagged('geomash') { Rails.logger.info("password=#{MARKER}") }
      Rails.logger.info(nil)
    end

    assert_includes logged, '[geomash]'
    refute_includes logged, MARKER
  end

  def test_rails_parameter_filtering_includes_the_credential_names
    assert_includes Rails.application.config.filter_parameters, :username
    assert_includes Rails.application.config.filter_parameters, :key
  end
end
