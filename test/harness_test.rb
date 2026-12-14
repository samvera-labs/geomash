# frozen_string_literal: true

require 'test_helper'
require 'tmpdir'
require 'open3'
require 'yaml'

class HarnessTest < ActiveSupport::TestCase
  def test_unrecorded_http_is_blocked
    assert_raises(WebMock::NetConnectNotAllowedError, VCR::Errors::UnhandledHTTPRequestError) do
      Typhoeus.get('https://data.getty.edu/vocab/tgn/1')
    end
  end

  def test_test_config_has_no_real_credentials
    assert Geomash.config[:geonames_username].to_s.start_with?('test-')
    assert Geomash.config[:mapquest_key].to_s.start_with?('test-')
    assert_equal true, Geomash.config[:tgn_enabled]
  end

  def test_swap_singleton_restores_original
    obj = Object.new
    def obj.greet = 'original'

    swap_singleton(obj, :greet, -> { 'swapped' }) do
      assert_equal 'swapped', obj.greet
    end
    assert_equal 'original', obj.greet
  end

  def test_swap_singleton_restores_after_error
    obj = Object.new
    def obj.greet = 'original'

    assert_raises(RuntimeError) do
      swap_singleton(obj, :greet, -> { 'swapped' }) { raise 'boom' }
    end
    assert_equal 'original', obj.greet
  end

  def test_swap_singleton_removes_method_that_was_not_defined_on_singleton
    obj = Object.new

    swap_singleton(obj, :to_s, -> { 'swapped' }) { assert_equal 'swapped', obj.to_s }
    refute_equal 'swapped', obj.to_s
    assert_empty obj.singleton_methods
  end

  def test_getty_fixture_dir_constant
    assert_equal File.expand_path('fixtures/getty', __dir__), GETTY_FIXTURE_DIR
    assert File.directory?(GETTY_FIXTURE_DIR)
  end

  def test_cassette_dir_is_absolute_and_independent_of_the_working_directory
    assert_equal File.expand_path('cassettes', __dir__), VCR.configuration.cassette_library_dir
  end

  SENSITIVE_HEADERS = %w[Authorization Cookie Set-Cookie Proxy-Authorization X-Api-Key].freeze

  def recorded_interaction
    headers = SENSITIVE_HEADERS.to_h { |name| [name, ['needle']] }.merge('Accept' => ['application/json'])
    request = VCR::Request.new(:get, 'https://data.getty.edu/vocab/tgn/1', nil, headers.dup)
    response = VCR::Response.new(VCR::ResponseStatus.new(200, 'OK'), headers.transform_keys(&:downcase),
                                 '{}', '1.1')
    VCR::HTTPInteraction.new(request, response)
  end

  def test_sensitive_headers_are_removed_from_recorded_cassettes
    Dir.mktmpdir do |dir|
      original = VCR.configuration.cassette_library_dir
      VCR.configuration.cassette_library_dir = dir
      begin
        VCR.use_cassette('scrub', record: :all) { VCR.current_cassette.record_http_interaction(recorded_interaction) }
      ensure
        VCR.configuration.cassette_library_dir = original
      end
      written = File.read(File.join(dir, 'scrub.yml'))

      refute_includes written, 'needle'
      SENSITIVE_HEADERS.each { |name| refute_match(/#{name}/i, written) }
      assert_includes written, 'Accept'
    end
  end

  def run_record_task(env = {})
    Open3.capture2e(env, RbConfig.ruby, '-S', 'rake', 'getty:record', chdir: File.expand_path('..', __dir__))
  end

  def test_record_task_aborts_when_an_explicit_test_file_is_missing
    output, status = run_record_task('TEST' => 'test/no_such_file_test.rb')

    refute_predicate status, :success?
    assert_includes output, 'test/no_such_file_test.rb'
    assert_includes output, 'does not exist'
  end

  # -- what is kept in recorded cassettes ----------------------------------------

  def test_strip_referred_to_by_removes_the_key_at_every_depth
    kept = { 'referred_to_by' => 1, 'k' => 2 }
    input = { 'a' => 1, 'referred_to_by' => [{ 'x' => 1 }],
              'identified_by' => [{ 'content' => 'n', 'referred_to_by' => ['s'], 'keep' => kept }] }

    assert_equal({ 'a' => 1, 'identified_by' => [{ 'content' => 'n', 'keep' => { 'k' => 2 } }] },
                 GeomashTestHelpers.strip_referred_to_by(input))
  end

  def test_only_successful_responses_are_worth_recording
    assert GeomashTestHelpers.recordable_status?(200)
    assert GeomashTestHelpers.recordable_status?(204)
    [0, 301, 404, 429, 503, nil].each { |code| refute GeomashTestHelpers.recordable_status?(code), code.inspect }
  end

  def interaction_with(code, body, uri: 'https://data.getty.edu/vocab/tgn/1')
    request = VCR::Request.new(:get, uri, nil, {})
    response = VCR::Response.new(VCR::ResponseStatus.new(code, ''), {}, body, '1.1')
    VCR::HTTPInteraction.new(request, response)
  end

  def test_xml_bodies_are_recorded_as_they_came
    xml = "<geonames>\n  <name>Z\u00fcrich</name>\n</geonames>\n"
    interaction = interaction_with(200, xml.b, uri: 'http://api.geonames.org/search')
    GeomashTestHelpers.prepare_for_recording(interaction)

    assert_equal xml, interaction.response.body
    assert_equal Encoding::UTF_8, interaction.response.body.encoding
  end

  def test_geonames_username_falls_back_to_the_test_config_name
    original = ENV.fetch('GEONAMES_USERNAME', nil)
    ENV['GEONAMES_USERNAME'] = ''

    assert_equal 'test-user', GeomashTestHelpers.geonames_username
    ENV['GEONAMES_USERNAME'] = 'someone else'

    assert_equal 'someone else', GeomashTestHelpers.geonames_username
  ensure
    ENV['GEONAMES_USERNAME'] = original
  end

  def test_geonames_record_task_aborts_without_a_username
    output, status = Open3.capture2e({ 'GEONAMES_USERNAME' => '' }, RbConfig.ruby, '-S', 'rake', 'geonames:record',
                                     chdir: File.expand_path('..', __dir__))

    refute_predicate status, :success?
    assert_includes output, 'set GEONAMES_USERNAME'
  end

  def test_recorded_cassettes_drop_failures_and_compact_json_without_referred_to_by
    Dir.mktmpdir do |dir|
      original = VCR.configuration.cassette_library_dir
      VCR.configuration.cassette_library_dir = dir
      begin
        VCR.use_cassette('hygiene', record: :all) do
          cassette = VCR.current_cassette
          cassette.record_http_interaction(interaction_with(503, '{}', uri: 'https://data.getty.edu/vocab/tgn/2'))
          cassette.record_http_interaction(interaction_with(0, '', uri: 'https://data.getty.edu/vocab/tgn/3'))
          cassette.record_http_interaction(interaction_with(200, "{\n \"a\": 1,\n \"referred_to_by\": [\"needle\"]\n}"))
        end
      ensure
        VCR.configuration.cassette_library_dir = original
      end
      written = YAML.safe_load_file(File.join(dir, 'hygiene.yml'))['http_interactions']

      assert_equal(['https://data.getty.edu/vocab/tgn/1'], written.map { |i| i['request']['uri'] })
      assert_equal '{"a":1}', written.first['response']['body']['string']
    end
  end
end
