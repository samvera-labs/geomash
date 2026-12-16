# frozen_string_literal: true

ENV['RAILS_ENV'] = 'test'

require 'bundler/setup'
require 'combustion'
require 'geomash'

Combustion.path = 'test/internal'

Combustion.initialize! do
  # Optional: inline Rails config overrides go here
  config.load_defaults Rails::VERSION::STRING.to_f
end

require 'rails/test_help'
require 'minitest/autorun'
require 'webmock/minitest'
require 'vcr'

require_relative 'support/helpers'
require_relative 'support/getty_docs'

# No test may reach the network. Getty and Geonames traffic is replayed from cassettes;
# re-recording is a deliberate step via `rake getty:record` / `rake geonames:record`.
WebMock.disable_net_connect!

VCR.configure do |config|
  config.cassette_library_dir = File.expand_path('cassettes', __dir__)
  config.hook_into :webmock
  config.default_cassette_options = {
    record: (ENV['GEOMASH_VCR_RECORD'] || 'none').to_sym,
    match_requests_on: %i[method uri body]
  }
  # The Geonames account name travels in the query string (URL-encoded) of every
  # request; it is stored as a placeholder and put back on replay.
  config.filter_sensitive_data('<GEONAMES_USERNAME>') { URI.encode_uri_component(GeomashTestHelpers.geonames_username) }
  # Cassettes must never carry credentials or session data, failed answers or
  # unused citation blocks.
  config.before_record { |interaction| GeomashTestHelpers.prepare_for_recording(interaction) }
  # Pause before every real request (only happens while recording) so Getty is
  # never hit in a burst.
  config.before_http_request(:real?) do
    sleep ENV.fetch('GEOMASH_RECORD_DELAY', 5).to_f
  end
  # A request no cassette answers is refused by VCR, but the Getty client turns
  # the refusal into UnavailableError (and TGN into nil), so a test could pass
  # through a retry path. Note each one; with_getty_cassette and
  # with_geonames_cassette fail on any.
  config.before_http_request(:unhandled?) do |request|
    GeomashTestHelpers.note_unhandled_request(request)
  end
end

ActiveSupport::TestCase.include GeomashTestHelpers
ActiveSupport::TestCase.setup { GeomashTestHelpers.clear_unhandled_requests }

# Deprecation warnings stay out of the suite's output; test/deprecation_test.rb
# turns them back on for the tests that assert them.
Geomash.deprecator.silenced = true
