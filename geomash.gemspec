# frozen_string_literal: true

$:.push File.expand_path("../lib", __FILE__)

# Maintain your gem's version:
require 'geomash/version'

# Describe your gem and declare its dependencies:
Gem::Specification.new do |s|
  s.name        = 'geomash'
  s.version     = Geomash::VERSION
  s.authors     = ['Boston Public Library']
  s.email       = ['sanderson@bpl.org', 'eenglish@bpl.org', 'bbarber@bpl.org']
  s.homepage    = 'https://github.com/samvera-labs/geomash'
  s.summary     = 'Parse string for potential geographic matches and return that data along with the TGN ID and Geonames ID.'
  s.description = 'Parse string for potential geographic matches and return that data along with the TGN ID and Geonames ID.'

  s.files = Dir['lib/**/*', 'config/geomash.yml.sample', 'README.md', 'CHANGELOG.md', 'LICENSE*']
  s.required_ruby_version = '>= 3.3'

  s.metadata['changelog_uri'] = 'https://github.com/samvera-labs/geomash/blob/main/CHANGELOG.md'
  s.metadata['rubygems_mfa_required'] = 'true'

  s.add_dependency 'activesupport', '>= 7.2'
  s.add_dependency 'countries', '>= 5.7'
  s.add_dependency 'geocoder', '~> 1.8'
  s.add_dependency 'htmlentities', '>= 4.4'
  s.add_dependency 'nokogiri', '>= 1.19.5'
  s.add_dependency 'typhoeus', '>= 1.6'

  s.add_development_dependency 'appraisal'
  s.add_development_dependency 'bundler'
  s.add_development_dependency 'combustion', '~> 1.5'
  s.add_development_dependency 'minitest'
  s.add_development_dependency 'rake'
  s.add_development_dependency 'rubocop', '~> 1.93.0'
  s.add_development_dependency 'rubocop-minitest'
  s.add_development_dependency 'rubocop-performance', '~> 1.5'
  s.add_development_dependency 'rubocop-rake'
  s.add_development_dependency 'sqlite3'
  s.add_development_dependency 'vcr'
  s.add_development_dependency 'webmock'
end
