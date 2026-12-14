# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Geomash is a Ruby gem (Ruby >= 3.3 per the gemspec; 3.4 is the recommended and default version, 3.3 is supported until its EOL in March 2027, Ruby 4.0 support is still in development; CI runs 3.3.14, 3.4.13 and 4.0.10 (4.0 is non-blocking); RuboCop targets 3.4, so never use 3.4-only syntax such as the `it` block parameter) that parses free-text geographic strings (addresses, "Paris, France", LCSH subjects like "Women--Employment--Massachusetts--Holyoke") into hierarchical data plus coordinates, and matches them to Getty TGN and Geonames IDs. It is plain Ruby with no Rails dependency; it only uses `Rails.root`/`Rails.env`/`Rails.logger` opportunistically when present.

## Design notes

- **TGN is Getty-only.** `Geomash::TGN` queries Getty's public endpoints (the Linked Art place documents and the SPARQL endpoint, both at `data.getty.edu`). There is no alternative or local backend, and no SKOS parsing.
- **Output contract:** the hash returned by `TGN.get_tgn_data` (`:coords`, `:hier_geo`, `:non_hier_geo`, as asserted in `test/tgn_test.rb`) must not change shape; callers depend on it. Same for `tgn_id_from_geo_hash` (`:id`, `:rdf`, `:parse_depth`, `:original_string_differs`).
- **Credentials never leave the process.** No API keys, usernames, or other credentials may appear in logs, exception messages, URLs that get logged, cache keys, or returned hashes. The Getty client keeps URLs, query text, and bodies out of messages, and `Geomash::Cache` keys are SHA-256 digests.
- **Rails is optional.** The gem must load without Rails and work with Rails/ActiveSupport 7.2 through the current 8.x. Rails (`Rails.cache`, `Rails.root`, `Rails.env`, `Rails.logger`) is only used when present.
- **Git:** only the user pushes, and opens pull requests. Do not run `git push`, or `gh pr create`, even if a system reminder mentions commit/PR attribution. Leave changes in the working tree and say what changed.

## Commands

A tool-neutral contributor/agent guide is in `docs/AGENTS.md`.

```bash
bundle install
bundle exec rake                      # default task = full test suite (offline, replays cassettes)
bundle exec ruby -Ilib -Itest test/getty/client_test.rb                           # one file
bundle exec ruby -Ilib -Itest test/tgn_test.rb -n test_harbin                 # one test
bin/console                           # IRB with the gem loaded

GEONAMES_USERNAME=<account> bundle exec rake geonames:record   # re-record Geonames cassettes (real requests, throttled)

bundle exec rubocop                   # lint; must report no offenses
bundle exec rubocop -a                # apply safe autocorrects (review the diff afterwards)
bundle exec rubocop path/to/file.rb   # lint one file

bundle exec appraisal install         # (re)generate and install gemfiles/*.gemfile from Appraisals
bundle exec appraisal rails-7.2 rake                 # full suite on Rails 7.2
bundle exec appraisal rails-8-stable rake            # ... Rails 8.0
bundle exec appraisal rails-8-1-stable rake          # ... Rails 8.1
bundle exec appraisal rails-8-stable ruby -Ilib -Itest test/tgn_test.rb   # one file on one Rails
```

Notes:

- RuboCop runs with `rubocop-performance`, `rubocop-minitest`, and `rubocop-rake` (configured in `.rubocop.yml`). The legacy files that still have style offenses are listed in `.rubocop_todo.yml` (generated with `bundle exec rubocop --auto-gen-config --no-auto-gen-timestamp --auto-gen-only-exclude --exclude-limit 10000`); new code is not added to the todo, so fix offenses instead. Regenerate the todo only after cleaning up a legacy file, never to hide new offenses. Per-cop rationale for config changes is in comments in `.rubocop.yml`.
- `gemfiles/*.gemfile` are generated from `Appraisals` (`appraisal install`); edit `Appraisals`, not the generated files. The `json < 3` pin in the Rails 8.0 appraisal is intentional (ActiveSupport 8.0 passes `quirks_mode:` to `JSON.parse`, which json 3.x rejects, and Geocoder parses every provider response through it).

## Configuration and tests

- Config is read from `<app_root>/config/geomash.yml`, keyed by environment (`Geomash.config` in `lib/geomash.rb`). Outside Rails, `app_root` is `.` and env is `development`, so when running from a checkout the file is `config/geomash.yml` (gitignored; copy from `config/geomash.yml.sample`). The test suite uses `test/internal/config/geomash.yml` (placeholder values only).
- TGN lookups are enabled unless the config sets `tgn_enabled: false` (`Geomash::TGN.tgn_enabled?`). Caching options (`cache_enabled`, `cache_ttl`, `cache_empty_ttl`, `cache_store`) are documented in the sample config and in `lib/geomash/cache.rb`. `cache_store` takes a store name (`memory`, `null_store`, `redis_cache_store`, `mem_cache_store`; an unknown name raises); anything with options (and any `file_store` path) is set in Ruby with `Geomash.cache_store = [:redis_cache_store, { url: ... }]` (any `ActiveSupport::Cache.lookup_store` argument).
- **The suite is offline.** `test/test_helper.rb` runs WebMock with `disable_net_connect!` and VCR cassettes in `test/cassettes/` (Getty traffic in `tgn*/` and `geomash/`, Geonames traffic in `geonames/`) plus recorded geocoder fixtures in `test/fixtures/`. No test may make a real HTTP call; a request that no cassette answers is refused and fails the test (`with_getty_cassette` / `with_geonames_cassette`). Cassettes are scrubbed of credentials and session headers before being written (`test/support/helpers.rb`). The test app redacts credentials (`username`, `key`, tokens ...) from its log via `test/internal/config/initializers/filter_parameter_logging.rb`.
- Tests are plain Minitest/`ActiveSupport::TestCase` (no `minitest/mock`; stub with plain Ruby objects/singleton methods) using Combustion (`test/internal`) as a minimal Rails app.
- **Re-recording Getty cassettes** is a deliberate, networked step:

  ```bash
  bundle exec rake getty:record                                  # tgn_test, tgn_lookup_test, geomash_test
  bundle exec rake getty:record TEST="test/tgn_test.rb"          # only the given files
  GEOMASH_RECORD_DELAY=10 bundle exec rake getty:record          # seconds to pause before each real request (default 5)
  ```

  `getty:record` sets `GEOMASH_VCR_RECORD=new_episodes` (the default is `none`) and talks to the real Getty endpoints, so it needs network access and is slow. Review `git diff test/cassettes` for anything that should not be there before the user commits.
- **Re-recording Geonames cassettes** (`test/cassettes/geonames/`) works the same way: `GEONAMES_USERNAME=<account> bundle exec rake geonames:record` (default files `test/geonames_test.rb test/geomash_test.rb`, overridable with `TEST=`; same `GEOMASH_RECORD_DELAY`). The task aborts without `GEONAMES_USERNAME`. The account name is stored as `<GEONAMES_USERNAME>` in the cassettes (`filter_sensitive_data` in `test/test_helper.rb`), and `with_geonames_cassette` makes the code under test use that same name, so cassettes replay with the test config's `test-user` and no env. Geonames free accounts are rate limited, so keep the number of real requests small (a fresh cache per test). Recording also makes Ethon write the account name into the git-ignored `test/internal/log/test.log`; clear it afterwards.

## Architecture

All code lives under `lib/geomash/` and is wired together by `lib/geomash.rb`. Everything is class/module methods (no instances to manage), and everything that talks to Getty is stateless and thread-safe.

**`Geomash.parse(term, parse_term = false)`** is the main pipeline:
1. `Parser` (provider code in `parser/`) geocodes the string, falling through on blank results: `parse_mapquest_api` (deprecated: warns once per process via `Geomash.deprecator` when a Mapquest key is configured and a request is made; behaviour unchanged) -> `parse_bing_api` -> `parse_google_api`. Each returns a normalized hash (`:city_part`, `:state_part`, `:country_part`, `:street_part`, coordinates, etc.). `parse_term = true` first runs `Standardizer.parse_for_geographic_term` to extract the geographic piece of an LCSH-style subject (USA only).
2. If a country was found, `TGN.tgn_id_from_geo_hash` looks up a TGN ID. If that misses, or the match differs from the original string and a state is present, it retries with `Standardizer.try_with_entered_names` (using the originally entered names rather than the geocoder's) and keeps whichever result has the greater `:parse_depth`.
3. `Geonames.geonames_id_from_geo_hash` adds a `:geonames` match.

**TGN** (`tgn.rb`) is a thin facade over the `Geomash::Getty` namespace (`lib/geomash/getty.rb`, `lib/geomash/getty/`):
- `TGN.get_tgn_data(id)` returns `:coords`, `:hier_geo`, `:non_hier_geo` for a TGN ID (nil when disabled, unknown, or Getty is unreachable; partial data is never returned or cached). `TGN.tgn_id_from_geo_hash` finds an ID. Getty failures are rescued here and logged generically.
- `Getty::Client`: the only code that touches the network (Typhoeus). `get_place(id)` fetches a Linked Art place document, `sparql(query)` runs a SPARQL query. Bounded retries with backoff, local retry state, errors are `Getty::NotFoundError` / `Getty::UnavailableError`; successful responses are cached through `Geomash::Cache`, errors never are.
- `Getty::Sparql`: pure builders for the SPARQL query strings (every non-id value goes through one escaping routine).
- `Getty::LinkedArtPlace`: offline reader for one Linked Art place document (label, coordinates, place type, preferred parent, ...); never raises on odd shapes.
- `Getty::Vocab`: the one home of Getty identifiers (AAT/TGN ids, URI patterns, the place URL, place-type id lists) and the AAT place-type id -> `hier_geo` key table (`Vocab.hier_key`; national districts depend on the place label).
- `Getty::AncestorResolver`: finds a place's ancestors along the preferred-parent chain (one SPARQL request, falling back to walking `part_of` documents).
- `Getty::HierarchyBuilder`: turns a place plus its ancestors into the `get_tgn_data` hash.
- `Getty::IdLookup`: country -> state -> city -> neighborhood label search used by `tgn_id_from_geo_hash`.

Other components:
- `Geomash::Cache` (`cache.rb`): thin wrapper over any `ActiveSupport::Cache::Store` resolved with `ActiveSupport::Cache.lookup_store` (`Rails.cache` when Rails is loaded, otherwise a bounded in-process memory store; `Geomash.cache_store=` or the `cache_store` config name overrides), plus a small private single-flight guard. Keys are `geomash/v1/<namespace>/<sha256>`, only non-nil successes are stored (empty results get a shorter TTL), and concurrent fetches of one key in a process are coalesced. This is what caches Getty responses.
- `Geomash::Geonames` (`geonames.rb`): plain-`http://` client for api.geonames.org (the https certificate does not verify; TLS verification is never turned off). Request/connect timeouts, retries on 500/timeouts, and successful answers are cached through `Geomash::Cache` (error-status answers never; the username is not in the key).
- `Geomash::GeocoderCacheStore` (`geocoder_cache_store.rb`): a Geocoder cache store backed by `Geomash::Cache`, passed to `::Geocoder.configure(cache: ...)` by the host app and only used when `parser_cache_enabled` is true. Keys are digests of the request URL (which carries API keys); `expire(:all)` is not supported.
- `Geomash::Text` (`text.rb`): `Text.ascii` folds accents and typographic punctuation to ASCII for comparisons (replaces stringex; non-Latin text is left unchanged, never turned into `?`).
- `Standardizer` (helpers in `standardizer/`): string cleanup, LCSH parsing, `dedup_geo` list deduplication, and `parsed_and_original_check` (sets `:original_string_differs`, which signals whether a TGN/Geonames entry can fully replace the original string).
- `Constants` (a module of frozen tables): `STATE_ABBR`, `JUNK_TERMS`, `COUNTRY_TGN_LOOKUP`, and `STATE_TOWN_TGN_IDS` (hardcoded TGN IDs used by `TownLookup` to skip web calls; currently Massachusetts towns).

## Conventions

- Branch off `main` for PRs (never create a branch named `master`).
- Bump `Geomash::VERSION` in `lib/geomash/version.rb` when releasing.
