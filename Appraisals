# frozen_string_literal: true

appraise 'rails-7.2' do
  gem 'rails', '~> 7.2.4'
end

appraise 'rails-8-stable' do
  gem 'rails', '~> 8.0.5'
  # ActiveSupport 8.0 calls JSON.parse(..., quirks_mode: true), which json 3.x
  # rejects; Geocoder parses every provider response through it.
  gem 'json', '< 3'
end

appraise 'rails-8-1-stable' do
  gem 'rails', '~> 8.1.4'
end
