# Geomash

This is a geographic parsing library. It is designed to take subject and other text strings and return hierarchical data
along with coordinates for that string.

Beyond regular parsing to mapquest api, bing api, and google api, it currently also supports Getty's TGN (Thesaurus of
Geographic Names) and Geonames.

## Installation

Add this line to your application's Gemfile:

    gem 'geomash'

The following options can all be configured. If a key or account below is skipped, the service that needs it is
not used. TGN is the exception: it needs no key, so it stays enabled unless `tgn_enabled` is set to `false`.

    tgn_enabled: <true or false>
    (NOTE: only `false` disables TGN lookups; if the key is omitted TGN stays enabled.)

    geonames API account: http://www.geonames.org/login

    Mapquest API key: http://developer.mapquest.com/web/products/open
    (NOTE: Mapquest support is deprecated and may be removed in a future release; configure `bing_key` or `google_key`
    instead. See "Deprecations" below.)

    Bing API key: http://www.bingmapsportal.com
    (NOTE: Only semi-reliable as a geographic source. Recommended to skip this as well).

Copy `config/geomash.yml.sample` to `config/geomash.yml` in the application that uses this gem and fill in the values
you have (the file is keyed by environment; shared settings sit in the `default` block, which each environment merges
with `<<: *default`). The sample contains placeholders only; `config/geomash.yml` is gitignored,
so keep real keys out of version control. If you have checked this repository out directly, run `rake` in the root to
run the unit tests (see "Running the tests" below; the suite uses its own committed config in `test/internal/config`
and needs no keys).

## Deprecations

Mapquest support is deprecated and may be removed in a future release (no decision has been made). Behaviour is
unchanged: when a `mapquest_key` is configured, Mapquest is still tried first. The first time a request to Mapquest is
about to be made, `Geomash.deprecator` (an `ActiveSupport::Deprecation`) warns once per process with a message that
contains neither the key nor the searched text. Apps that never set a `mapquest_key` see nothing. To silence it, set
`Geomash.deprecator.silenced = true`; to route it somewhere else, set `Geomash.deprecator.behavior`. To move off
Mapquest, remove `mapquest_key` and configure `bing_key` or `google_key`.

## Usage

For the full parsing of a known geographic string (for example, "421 S Salisbury St, Raleigh, NC 27601" or
"Paris, France"), do that following:

    Geomash.parse('<string>')

For parsing of a LCSH subject (or similar) with geographic data located in the USA currently (such as
"Chicopee (Mass.) -- City Directories", "Women--Employment--Massachusetts--Holyoke", or "Palmer (Mass) - history"),
then pass in a second parameter of true to indicate an attempt to parse the string. NOTE: As the BPL is a USA based
organization, this is currently limited to USA locations. I'd be happy to work with an international entity to expand
this parsing. :)

    Geomash.parse('<string>', true)

Once that is complete, any coordinates returned will be near-exact location coordinates, otherwise that is left blank.
In addition, you may have received a tgn_id or a geonames_id (if those are configured and a match was found) along with
if those entries can completely replace the geographic data of the original string (for example,
"421 S Salisbury St, Raleigh, NC 27601" has a street address part that those hierarchies cannot duplicate).
To get the hierarchy, official coordinates, and other information, use the functions below:

    Geomash::Geonames.get_geonames_data(geonames_id)

    Geomash::TGN.get_tgn_data(tgn_id)

The are also several functions in the Geomash::Standardizer that may be useful. For instance, there is a geographic list
dedupper. So, if you have ['Saigon, Vietnam', 'Saigon (Vietnam)'], it can reduce that down to just ['Saigon, Vietnam'].
In addition, passing "true" as the second variable will eliminate less specific cases, or an array of
['Saigon, Vietnam', 'Saigon (Vietnam)', 'Vietnam'] would return the same end result.

Within Geomash::TownLookup, there is a town listing for Massachusetts that one can use by the following:

    Geomash::TownLookup.state_town_lookup('MA', <string to parse>)

Feel free to add your own location to this as a potential shortcut from hitting web APIs. Currently this only supports
TGN and needs to be refactored to support other needs.

## Locations of some code bits to use pieces of this:

For direct access to various geographic APIs, see Geomash::Parser.

The LCSH helpers (for example `LCSHize`) are in: Geomash::Standardizer.

Most of the Geonames functions are in: Geomash::Geonames

## TGN (Getty) lookups

TGN data comes from Getty's public endpoints at `data.getty.edu`: the Linked Art place documents
(`https://data.getty.edu/vocab/tgn/<id>`) and the SPARQL endpoint (`https://data.getty.edu/vocab/sparql`). No
account or key is needed and there is no alternative or local backend.

* `Geomash::TGN.get_tgn_data(tgn_id)` returns a hash with `:coords`, `:hier_geo` and `:non_hier_geo`.
* `Geomash::TGN.tgn_id_from_geo_hash(geo_hash)` returns `:id`, `:rdf` (`https://data.getty.edu/vocab/tgn/<id>`),
  `:parse_depth` and `:original_string_differs`.
* Both return `nil` when TGN is disabled, when the id or place is unknown, and when Getty cannot be reached after a few
  retries. Partial data is never returned or cached.
* Set `tgn_enabled: false` in `geomash.yml` to turn TGN lookups off; no request is made while it is off. If the key is
  omitted TGN stays enabled. `Geomash::TGN.tgn_enabled?` reports the current setting.

## Optional caching

### Getty responses

Getty place documents and SPARQL results (and the parsed `get_tgn_data` result) are cached. The store is `Rails.cache`
when Rails is loaded and has a cache, otherwise an in-process memory store. Only successful results are cached; errors
never are, and an empty "no match" result is kept for a shorter time. Cache keys are SHA-256 digests. All settings
are optional and live in `geomash.yml`:

    cache_enabled: true      # only the literal false disables caching
    cache_ttl: 604800        # seconds a Getty response is kept (default 7 days)
    cache_empty_ttl: 3600    # seconds an empty (no match) result is kept (default 1 hour)
    cache_store: rails       # a store name (see below); "rails" or unset uses Rails.cache when available

These settings (`cache_enabled`, `cache_ttl`, `cache_store`) also govern `Geomash::GeocoderCacheStore` (see below),
whose default ttl is `cache_ttl`.

If `Rails.cache` is a `NullStore` (the Rails default in the test environment, and in development unless caching is
enabled), nothing is cached at all. Set `cache_store: memory` to use the in-process store instead.

#### Choosing the store

The store is any ActiveSupport cache store. In `geomash.yml`, `cache_store` takes a store name: `memory` (alias of
`memory_store`, bounded at 32 MB per process), `null_store` (no caching), `redis_cache_store` or `mem_cache_store` (the last two need the host app's `redis` / `dalli` gems and use the
library defaults). An unknown name raises an `ArgumentError`. Connection options and `file_store` paths never come from `geomash.yml`
(a shared temp directory is not a safe default); to use them, assign the store in code, for example in an initializer. It takes precedence over `cache_store` and accepts
whatever `ActiveSupport::Cache.lookup_store` does (a store, a Symbol, or an Array of a Symbol and its arguments):

    Geomash.cache_store = :memory_store
    Geomash.cache_store = [:memory_store, { size: 64.megabytes }]
    Geomash.cache_store = [:file_store, '/tmp/geomash']
    Geomash.cache_store = [:redis_cache_store, { url: ENV['REDIS_URL'] }]
    Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new
    Geomash.cache_store = nil    # back to the automatic choice

A `NullStore` means no caching. Geomash keeps a small in-process guard so that threads missing the same uncached key
make one Getty request between them; across processes, the store's own `race_condition_ttl` handling applies.

### Geocoder requests

You can also cache geocoder requests to reduce the number of HTTP requests you make and avoid hitting query limits.
Add the following to an initializer of the application using this gem:

    ::Geocoder.configure(cache: Geomash::GeocoderCacheStore.new)
    ::Geocoder.configure(cache: Geomash::GeocoderCacheStore.new(ttl: 3600)) # optional ttl in seconds

The store is backed by the same cache as above (`Rails.cache` when Rails is loaded, the in-process store otherwise) and
follows the same `cache_enabled`, `cache_ttl` and `cache_store` settings; with a `NullStore` it caches nothing.
Cache keys are hashed digests (the geocoder URL, which carries API keys, is never used as a key). `cache.expire(:all)`
is not supported; expiring a single URL works.

The following YML setting makes Geomash remove the cached geocoder response for a search term when a geocoding request
for that term raises an error (a network failure, or Geocoder's over-query-limit error), so a bad entry is not served
again. Only that term's entry is removed; blank results are not treated as failures:

    parser_cache_enabled: <true or false>

It is safe to leave on without a configured geocoder cache.

## Ruby support

| Ruby | Status |
|---|---|
| 3.4 | Recommended and the development default (`.ruby-version`). |
| 3.3 | Supported until Ruby 3.3 reaches end of life in March 2027; the code must keep working on it until then. |
| 4.0 | Support is in development. CI runs it, but a failure there does not block a change. |

## Upgrading to 0.6.0

0.6.0 is a breaking release.

* **Requirements:** Ruby >= 3.3 (3.4 is recommended and loads without warnings; see "Ruby support") and ActiveSupport 7.2 or newer (Rails is optional; 7.2 through 8.1 are tested).
* **stringex is no longer a dependency.** Accent folding for comparisons now lives in `Geomash::Text.ascii`.
* **TGN now uses Getty's current endpoints** (Linked Art and SPARQL at `data.getty.edu`) instead of the old TGN
  vocabulary files. The shape of the hashes is unchanged, but values come from Getty's current data, so some
  labels, parents and coordinates may differ from what 0.5.x returned (for example a region's preferred name, or the
  hierarchy keys in `:hier_geo`, which depend on the place types in a place's ancestry). `:rdf` is now
  `https://data.getty.edu/vocab/tgn/<id>` and points to that place's JSON-LD document.
* **Removed:** `Geomash::AutoexpireCacheDalli` and `Geomash::AutoexpireCacheRedis`. Use `Geomash::GeocoderCacheStore`
  (see "Geocoder requests" above) with whatever store `Rails.cache` is configured to use.
* **Removed:** Blazegraph support (the optional local TGN/AAT triple store). A `blazegraph:` key left in an existing
  `geomash.yml` is ignored without error; you can delete it.
* **`tgn_enabled: false` now really disables TGN lookups.** Before, the setting had no effect.
* `TGN.get_tgn_data` and `TGN.tgn_id_from_geo_hash` return `nil` when Getty is unreachable.
* **Deprecated:** Mapquest support (see "Deprecations" above). Nothing changes yet; a `mapquest_key` now produces a
  one-time deprecation warning.
* **Cache store settings are stricter.** An unrecognised `cache_store` name in `geomash.yml` now raises an
  `ArgumentError` (the message names the setting, never its value); before, it silently fell back to `Rails.cache`.
  `rails` or leaving it unset still means `Rails.cache`. There is no `file_store` config name; set a file store from
  Ruby with `Geomash.cache_store = [:file_store, path]`. Any `ActiveSupport::Cache.lookup_store` argument works there.
* **Geonames:** answers are cached through `Geomash::Cache` (never an error answer, and the username is not part of the
  key), requests time out (5 s connect, 20 s total) and a timeout is retried like an HTTP 500. After three failed
  attempts the search raises a generic error and `get_geonames_data` returns `{}`. The service is still reached over
  `http://` because its https certificate does not verify (TLS verification is not switched off).
* **`Standardizer` changes:** `strip_value` and `LCSHize` no longer use `Fixnum` (they raised `NameError` on Ruby 3.2+
  for most input) and `utf8Encode` no longer needs ActionView. It uses Nokogiri's HTML5 parser, so entities written
  without a semicolon (`&amp`, `&copy`) are decoded too, and script and style text is dropped. Snake_case aliases
  `lcshize` and `utf8_encode` were added; the old names still work. `LCSHize('')` returns `nil` instead of raising.
* **`TownLookup.state_town_lookup` picks the longest matching town name** ("East Boston" over "Boston"). This fixes
  one wrong answer: `('MA', 'Wareham')` used to return Ware's TGN id (`2050814`) and now returns Wareham's (`2050815`).
  An unknown state or a blank string returns `nil`.
* **`Geomash::Constants` is a module of frozen tables** (it was a class; nothing instantiated it). The constants and
  their contents are unchanged.
* **Non-Latin text is no longer transliterated.** `Geomash::Text.ascii` folds accents and typographic punctuation to
  ASCII for comparisons but leaves other scripts as they are, so two different non-Latin names never compare equal.
* **Known limits of the ID lookup:** first-level divisions are searched a bounded number of levels below the country
  (1 below the United States, 2 below other countries), so a state-type place nested deeper is reported as not found
  and the lookup stops at the country. A city lookup without a state in a very large country can exceed the SPARQL
  timeout, in which case the lookup returns `nil` (and the failure is not cached).
* **Rails 8.0 with json 3.x:** ActiveSupport 8.0.x passes `quirks_mode:` to `JSON.parse`, which json 3.x rejects, and
  Geocoder parses its responses that way. On Rails 8.0 pin `json` to `< 3`.

## Running the tests

    bundle install
    bundle exec rake                        # whole suite, offline
    bundle exec rubocop                     # lint, must report no offenses

The suite never makes real HTTP requests: WebMock refuses them, Getty and Geonames answers are replayed from VCR
cassettes in `test/cassettes/` (recorded from the real services), and the geocoder answers are canned fixtures in
`test/fixtures/`. A request no cassette answers
fails the test. Tests use Combustion (`test/internal`) as a minimal Rails app and need no credentials.

To run against each supported Rails version (gemfiles are generated from `Appraisals`):

    bundle exec appraisal install
    bundle exec appraisal rails-7.2 rake
    bundle exec appraisal rails-8-stable rake
    bundle exec appraisal rails-8-1-stable rake

Re-recording the Getty and Geonames cassettes is a deliberate step that talks to the real services, is slow, and needs
network access (the Geonames account name is read from the environment and never stored in a cassette):

    bundle exec rake getty:record                            # tgn_test, tgn_lookup_test, geomash_test
    bundle exec rake getty:record TEST="test/tgn_test.rb"    # only the given files
    GEOMASH_RECORD_DELAY=10 bundle exec rake getty:record    # seconds to pause before each real request (default 5)
    GEONAMES_USERNAME=<account> bundle exec rake geonames:record   # the same for the Geonames cassettes

Review `git diff test/cassettes` before committing recorded changes.

## Contributing

If you're working on PR for this project, create a feature branch off of `main`.

This repository follows the [Samvera Community Code of Conduct](https://samvera.atlassian.net/wiki/spaces/samvera/pages/405212316/Code+of+Conduct) and [language recommendations](https://github.com/samvera/maintenance/blob/master/templates/CONTRIBUTING.md#language).  Please ***do not*** create a branch called `master` for this repository or as part of your pull request; the branch will either need to be removed or renamed before it can be considered for inclusion in the code base and history of this repository.

### Steps

1. As this is geared for our use case, let me know about your interest in this gem and how you would like it to function.
2. Fork it
3. Create your feature branch (`git checkout -b my-new-feature`)
4. Commit your changes (`git commit -am 'Added some feature'`)
5. Push to the branch (`git push origin my-new-feature`)
6. Create new Pull Request
