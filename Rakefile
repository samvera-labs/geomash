# frozen_string_literal: true

begin
  require 'bundler/setup'
rescue LoadError
  puts 'You must `gem install bundler` and `bundle install` to run rake tasks'
end

require 'rdoc/task'

RDoc::Task.new(:rdoc) do |rdoc|
  rdoc.rdoc_dir = 'rdoc'
  rdoc.title    = 'Geomash'
  rdoc.options << '--line-numbers'
  rdoc.rdoc_files.include('README.md')
  rdoc.rdoc_files.include('lib/**/*.rb')
end

Bundler::GemHelper.install_tasks

require 'rake/testtask'

Rake::TestTask.new(:test) do |t|
  t.libs << 'lib'
  t.libs << 'test'
  t.test_files = FileList['test/**/*_test.rb']
  t.verbose = false
end

# Runs the given test files in a fresh Ruby with VCR set to record new episodes
# (real requests, throttled by GEOMASH_RECORD_DELAY).
def record_cassettes(task_name, default_files)
  explicit = ENV.key?('TEST')
  files = (explicit ? ENV.fetch('TEST', nil) : default_files).split
  existing, missing = files.partition { |f| File.exist?(f) }
  if explicit && missing.any?
    abort "#{task_name}: #{missing.join(', ')} does not exist; check the TEST value (nothing was recorded)"
  end

  missing.each { |f| puts "#{task_name}: skipping #{f} (does not exist yet)" }
  return puts("#{task_name}: nothing to record") if existing.empty?

  loader = 'ARGV.each { |f| require File.expand_path(f) }'
  ok = system({ 'GEOMASH_VCR_RECORD' => 'new_episodes' }, RbConfig.ruby, '-Ilib', '-Itest', '-e', loader, *existing)
  abort "#{task_name}: test run failed" unless ok
end

namespace :getty do
  desc 'Re-record Getty VCR cassettes (real requests, throttled). Override files with TEST="a.rb b.rb"'
  task :record do
    record_cassettes('getty:record', 'test/tgn_test.rb test/tgn_lookup_test.rb test/geomash_test.rb')
  end
end

namespace :geonames do
  desc 'Re-record Geonames VCR cassettes (real requests, throttled; needs GEONAMES_USERNAME). ' \
       'Override files with TEST="a.rb b.rb"'
  task :record do
    if ENV['GEONAMES_USERNAME'].to_s.strip.empty?
      abort 'geonames:record: set GEONAMES_USERNAME to a Geonames account name (nothing was recorded)'
    end

    record_cassettes('geonames:record', 'test/geonames_test.rb test/geomash_test.rb')
  end
end

task default: :test
