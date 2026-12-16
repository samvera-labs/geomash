# frozen_string_literal: true

GETTY_FIXTURE_DIR = File.expand_path('../fixtures/getty', __dir__)
GEOCODER_FIXTURE_DIR = File.expand_path('../fixtures/geocoder', __dir__)
GEONAMES_FIXTURE_DIR = File.expand_path('../fixtures/geonames', __dir__)
PARSER_RESULTS_FIXTURE = File.expand_path('../fixtures/parser_results.yml', __dir__)

require 'json'
require 'cgi/escape'
require 'yaml'

module GeomashTestHelpers
  SENSITIVE_HEADERS = %w[authorization cookie set-cookie proxy-authorization x-api-key].freeze

  # Removes credential and session headers (any letter case) from both sides
  # of a recorded VCR interaction.
  def self.scrub_sensitive_headers(interaction)
    [interaction.request, interaction.response].each do |message|
      message.headers&.delete_if { |name, _| SENSITIVE_HEADERS.include?(name.to_s.downcase) }
    end
  end

  # Only successful answers belong in a cassette (a 503 or a dropped connection
  # is retried away at record time and would only slow every replay).
  def self.recordable_status?(code)
    code.to_i.between?(200, 299)
  end

  # Getty's "referred_to_by" blocks (citations) are never read and dominate
  # the size of a place document.
  def self.strip_referred_to_by(node)
    case node
    when Hash then node.except('referred_to_by').transform_values { |value| strip_referred_to_by(value) }
    when Array then node.map { |value| strip_referred_to_by(value) }
    else node
    end
  end

  # Only JSON bodies are rewritten; the XML Geonames answers are kept as recorded.
  def self.compact_json_body(body)
    return body unless body.to_s.lstrip.start_with?('{', '[')

    JSON.generate(strip_referred_to_by(JSON.parse(body)))
  rescue JSON::ParserError, TypeError
    body
  end

  # The Geonames account name used by the code under test while a Geonames
  # cassette is in use: the real one while recording (GEONAMES_USERNAME), the
  # committed test config's name otherwise. VCR stores it as a placeholder, so
  # a recorded cassette replays with either. Never print this value.
  def self.geonames_username
    ENV['GEONAMES_USERNAME'].to_s.strip.then { |name| name.empty? ? 'test-user' : name }
  end

  # A body read as raw bytes would be written to the cassette as an opaque
  # escaped string; keep it readable when it is valid UTF-8.
  def self.utf8_body(body)
    text = body.to_s.dup.force_encoding(Encoding::UTF_8)
    text.valid_encoding? ? text : body
  end

  # Everything done to an interaction before it is written to a cassette.
  def self.prepare_for_recording(interaction)
    scrub_sensitive_headers(interaction)
    if recordable_status?(interaction.response.status.code)
      interaction.response.body = compact_json_body(utf8_body(interaction.response.body))
    else
      interaction.ignore!
    end
  end

  @unhandled_requests = []
  UNHANDLED_REQUESTS_LOCK = Mutex.new
  private_constant :UNHANDLED_REQUESTS_LOCK

  # Records a request VCR could not answer, as "METHOD URI" (without any query
  # string, which is where an API key or account name would sit) plus, for a
  # Getty SPARQL query, the label it searched for and, for a Geonames search,
  # the searched text (neither holds credentials; no other body, header or
  # parameter is kept).
  def self.note_unhandled_request(request)
    line = "#{request.method.to_s.upcase} #{request.uri.to_s.sub(/[?#].*\z/m, '')}"
    label = CGI.unescape(request.body.to_s)[/LCASE\(STR\(\?l\)\) = "([^"]*)"/, 1]
    line += " (label #{label.inspect})" if label
    search = request.uri.to_s[/[?&]q=([^&#]*)/, 1] if request.uri.to_s.include?('api.geonames.org')
    line += " (search #{CGI.unescape(search).inspect})" if search
    UNHANDLED_REQUESTS_LOCK.synchronize { @unhandled_requests << line }
  end

  def self.unhandled_requests
    UNHANDLED_REQUESTS_LOCK.synchronize { @unhandled_requests.dup }
  end

  def self.clear_unhandled_requests
    UNHANDLED_REQUESTS_LOCK.synchronize { @unhandled_requests.clear }
  end

  # Runs the block with the named VCR cassette (test/cassettes/<name>.yml).
  # With the default record mode (:none) any request not in the cassette
  # raises, so no real Getty traffic can happen. Getty's client swallows that
  # refusal (UnavailableError, then nil from TGN), which could hide a missing
  # recording behind a retry path, so the test fails here if any request in the
  # block found no answer in the cassette. The guard applies to the block's
  # own run; a block that raises reports its own error instead.
  def with_getty_cassette(name, &)
    GeomashTestHelpers.clear_unhandled_requests
    result = VCR.use_cassette(name, &)
    missed = GeomashTestHelpers.unhandled_requests

    assert_empty missed, "cassette #{name} has no answer for:\n#{missed.join("\n")}"
    result
  end

  # Runs the block with the Geonames cassette test/cassettes/geonames/<name>.yml
  # and with the Geonames username that cassette was recorded under (see
  # GeomashTestHelpers.geonames_username). Fails on any request the cassette
  # cannot answer, like with_getty_cassette; the guard only looks at requests
  # made inside the block, so it nests inside a Getty cassette.
  def with_geonames_cassette(name, &)
    already_missed = GeomashTestHelpers.unhandled_requests.size
    result = swap_singleton(Geomash::Geonames, :geonames_username, -> { GeomashTestHelpers.geonames_username }) do
      VCR.use_cassette("geonames/#{name}", &)
    end
    missed = GeomashTestHelpers.unhandled_requests.drop(already_missed)

    assert_empty missed, "cassette geonames/#{name} has no answer for:\n#{missed.join("\n")}"
    result
  end

  # Provider endpoints and the query parameter that carries the searched text.
  # Hosts and paths are matched with patterns, never with an API key, so a
  # stub works whatever (dummy) key the test config holds.
  GEOCODER_PROVIDERS = {
    google: { url: %r{\Ahttps?://maps\.googleapis\.com/maps/api/geocode/json}, text_param: 'address' },
    mapquest: { url: %r{\Ahttps?://(www|open)\.mapquestapi\.com/geocoding/v1/address}, text_param: 'location' },
    bing: { url: %r{\Ahttps?://dev\.virtualearth\.net/REST/v1/Locations}, text_param: 'q' }
  }.freeze

  def geocoder_fixture(name)
    File.read(File.join(GEOCODER_FIXTURE_DIR, name))
  end

  def geonames_fixture(name)
    File.read(File.join(GEONAMES_FIXTURE_DIR, name))
  end

  # The normalized Parser results in test/fixtures/parser_results.yml as
  # { term => hash with symbol keys }, ready for stub_parser_results.
  def parser_results_fixture
    YAML.safe_load_file(PARSER_RESULTS_FIXTURE).transform_values(&:deep_symbolize_keys)
  end

  # Registers a WebMock stub answering a geocoding request for +term+ with the
  # canned JSON in test/fixtures/geocoder/<fixture>. Returns the stub, so tests
  # can `assert_requested(stub)`.
  def stub_geocoder(provider, term, fixture)
    config = GEOCODER_PROVIDERS.fetch(provider)
    stub_request(:get, config[:url])
      .with { |request| request.uri.query_values&.fetch(config[:text_param], nil) == term }
      .to_return(status: 200, body: geocoder_fixture(fixture), headers: { 'Content-Type' => 'application/json' })
  end

  # Replaces the three Parser entry points with canned normalized hashes.
  #
  #   stub_parser_results('Boston, MA' => { city_part: 'Boston', ... }) { |calls| ... }
  #
  # The table (term => hash) answers every provider. A term missing from it
  # answers {} (what the real Parser returns for "no result"). Each answer is a
  # copy. The block receives the call log, an array of
  # [provider, term, parse_term_flag] in call order, for asserting the
  # fallback order. Use stub_parser_providers for per-provider answers.
  def stub_parser_results(results, &)
    stub_parser_providers(mapquest: results, bing: results, google: results, &)
  end

  # Like stub_parser_results with a separate table per provider, e.g. a blank
  # Mapquest and a Bing hit: stub_parser_providers(bing: { 'Boston, MA' => hash }).
  def stub_parser_providers(mapquest: {}, bing: {}, google: {}, &block)
    calls = []
    stubs = { mapquest: mapquest, bing: bing, google: google }.map do |provider, table|
      responder = lambda do |term, parse_term_flag = false|
        calls << [provider, term, parse_term_flag]
        (table[term] || {}).dup
      end
      [:"parse_#{provider}_api", responder]
    end
    run = stubs.reverse.inject(-> { yield(calls) }) do |inner, (method_name, responder)|
      -> { swap_singleton(Geomash::Parser, method_name, responder, &inner) }
    end
    run.call
  end

  # Temporarily replaces +method_name+ on +obj+ (a singleton method, e.g. a
  # class method) with +callable+, restoring the original afterwards.
  # Works on Minitest 5 and 6 (no minitest/mock needed).
  def swap_singleton(obj, method_name, callable)
    singleton = obj.singleton_class
    owned = singleton.method_defined?(method_name, false) ||
            singleton.private_method_defined?(method_name, false)
    original = singleton.instance_method(method_name) if owned

    singleton.send(:remove_method, method_name) if owned
    singleton.send(:define_method, method_name) do |*args, **kwargs, &block|
      callable.call(*args, **kwargs, &block)
    end
    begin
      yield
    ensure
      singleton.send(:remove_method, method_name)
      singleton.send(:define_method, method_name, original) if owned
    end
  end
end
