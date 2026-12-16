# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# The gem must load and work without Rails (Rails stays optional). The suite
# itself runs under Rails (Combustion), so the no-Rails path is proven in a
# fresh Ruby process that never requires it.
class NoRailsLoadTest < ActiveSupport::TestCase
  LIB = File.expand_path('../lib', __dir__)

  # Runs +code+ in a clean subprocess from an empty directory (so no
  # config/geomash.yml exists), inheriting the current bundle. Returns
  # [stdout, stderr, status].
  def run_without_rails(code, chdir: nil)
    Dir.mktmpdir('geomash-no-rails') do |tmp|
      Open3.capture3(subprocess_env, RbConfig.ruby, "-I#{LIB}", '-e', code, chdir: chdir || tmp)
    end
  end

  def subprocess_env
    env = { 'RAILS_ENV' => nil, 'RACK_ENV' => nil }
    env['BUNDLE_GEMFILE'] = Bundler.default_gemfile.to_s
    env['RUBYOPT'] = [ENV.fetch('RUBYOPT', nil), '-rbundler/setup'].compact.join(' ')
    env
  end

  def test_loads_without_rails_and_uses_a_memory_store
    out, err, status = run_without_rails(<<~RUBY)
      abort 'Rails is loaded' if defined?(Rails)
      require 'geomash'
      abort 'Rails got loaded by geomash' if defined?(Rails)
      abort 'wrong cache store' unless Geomash::Cache.store.is_a?(ActiveSupport::Cache::MemoryStore)
      puts Geomash::VERSION
    RUBY

    assert_predicate status, :success?, "subprocess failed: #{err}"
    assert_equal Geomash::VERSION, out.strip
    assert_empty err
  end

  def test_standardizer_strips_markup_without_rails_or_action_view
    out, err, status = run_without_rails(<<~RUBY)
      require 'geomash'
      abort 'Rails is loaded' if defined?(Rails)
      abort 'ActionView is loaded' if defined?(ActionView)
      puts Geomash::Standardizer.utf8Encode("<b>Bo&amp;ston</b>\\n")
      puts Geomash::Standardizer.strip_value(5)
      puts Geomash::Standardizer.LCSHize('boston--history.')
    RUBY

    assert_predicate status, :success?, "subprocess failed: #{err}"
    assert_equal ['Bo&ston', '5', 'Boston--history'], out.lines.map(&:chomp)
    refute_includes err, 'ActionView'
  end

  def test_works_without_rails_and_without_a_config_file
    out, err, status = run_without_rails(<<~RUBY)
      require 'geomash'
      abort 'config file unexpectedly present' if File.exist?(Geomash.config_path)
      abort 'config not empty' unless Geomash.config.empty?
      abort 'config not indifferent' unless Geomash.config.is_a?(ActiveSupport::HashWithIndifferentAccess)
      abort 'tgn disabled' unless Geomash::TGN.tgn_enabled?
      abort 'cache disabled' unless Geomash::Cache.enabled?
      calls = 0
      2.times { Geomash::Cache.fetch(:probe, 'x') { calls += 1; 'v' } }
      abort "cache did not memoize (\#{calls})" unless calls == 1
      puts 'ok'
    RUBY

    assert_predicate status, :success?, "subprocess failed: #{err}"
    assert_equal 'ok', out.strip
    assert_empty err
  end

  def test_paths_env_and_logger_default_without_rails
    out, err, status = run_without_rails(<<~RUBY)
      require 'geomash'
      abort 'Rails is loaded' if defined?(Rails)
      puts Geomash.app_root, Geomash.env, Geomash.config_path, Geomash.logger.inspect
    RUBY

    assert_predicate status, :success?, "subprocess failed: #{err}"
    assert_equal ['.', 'development', File.join('.', 'config', 'geomash.yml'), 'nil'], out.lines.map(&:chomp)
    assert_empty err
  end

  def test_app_root_constant_is_used_without_rails
    out, err, status = run_without_rails(<<~RUBY)
      APP_ROOT = '/srv/app'
      require 'geomash'
      puts Geomash.app_root, Geomash.config_path
    RUBY

    assert_predicate status, :success?, "subprocess failed: #{err}"
    assert_equal ['/srv/app', '/srv/app/config/geomash.yml'], out.lines.map(&:chomp)
  end
end

# Geomash.config reads config/geomash.yml under app_root; exercise the file
# handling directly against temp directories.
class ConfigFileTest < ActiveSupport::TestCase
  def setup
    super
    @saved_config = Geomash.instance_variable_get(:@config)
    Geomash.instance_variable_set(:@config, nil)
  end

  def teardown
    Geomash.instance_variable_set(:@config, @saved_config)
    super
  end

  def with_config_file(contents, &)
    Dir.mktmpdir('geomash-config') do |dir|
      unless contents.nil?
        FileUtils.mkdir_p(File.join(dir, 'config'))
        File.write(File.join(dir, 'config', 'geomash.yml'), contents)
      end
      swap_singleton(Geomash, :app_root, -> { dir }) do
        swap_singleton(Geomash, :env, -> { 'test' }, &)
      end
    end
  end

  def test_missing_file_yields_empty_indifferent_config
    with_config_file(nil) do
      assert_empty Geomash.config
      assert_kind_of ActiveSupport::HashWithIndifferentAccess, Geomash.config
      assert_nil Geomash.config[:geonames_username]
    end
  end

  def test_missing_file_leaves_settings_at_their_defaults
    with_config_file(nil) do
      assert_predicate Geomash::TGN, :tgn_enabled?
      assert_predicate Geomash::Cache, :enabled?
      assert_equal Geomash::Cache::DEFAULT_TTL, Geomash::Cache.default_ttl
    end
  end

  def test_reads_the_current_env_section_with_indifferent_access
    with_config_file("test:\n  timeout: 7\ndevelopment:\n  timeout: 1\n") do
      assert_equal 7, Geomash.config[:timeout]
      assert_equal 7, Geomash.config['timeout']
    end
  end

  def test_yaml_anchors_and_merge_keys_are_supported
    yaml = "base: &base\n  timeout: 3\ntest:\n  <<: *base\n  bing_key: k\n"
    with_config_file(yaml) do
      assert_equal 3, Geomash.config[:timeout]
      assert_equal 'k', Geomash.config[:bing_key]
    end
  end

  def test_env_section_absent_yields_empty_config
    with_config_file("production:\n  timeout: 9\n") do
      assert_empty Geomash.config
    end
  end

  def test_empty_file_yields_empty_config
    with_config_file('') do
      assert_empty Geomash.config
    end
  end

  def test_malformed_yaml_still_raises
    with_config_file("test: [unclosed\n  - : :\n") do
      assert_raises(Psych::SyntaxError) { Geomash.config }
    end
  end
end
