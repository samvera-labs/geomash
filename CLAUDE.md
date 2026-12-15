# CLAUDE.md

Guidance for Claude Code (claude.ai/code) in this repository. Contributor rules, test and re-recording details are in
`docs/AGENTS.md`; component-level architecture is in `docs/superpowers/notes/architecture.md`.

## Overview

Geomash is a plain-Ruby gem that parses free-text geographic strings (addresses, "Paris, France", LCSH subjects like
"Women--Employment--Massachusetts--Holyoke") into hierarchical data plus coordinates, and matches them to Getty TGN and
Geonames IDs.

What it does:
- Geocodes a string through the configured providers (Mapquest (deprecated), Bing, Google via Geocoder) and normalizes
  the answer into one hash (`:city_part`, `:state_part`, `:country_part`, `:street_part`, coordinates, and
  `:standardized_term`).
- Finds the matching Getty TGN and Geonames IDs, flagging whether the match can replace the original string
  (`:original_string_differs`).
- Retrieves a TGN place's coordinates and hierarchy (`TGN.get_tgn_data`) from Getty's public endpoints.
- Caches Getty and Geonames answers (and, optionally, geocoder responses) through any `ActiveSupport::Cache` store;
  errors are never cached.

Support:
- Ruby >= 3.3 (gemspec). 3.4 is recommended and the default; 3.3 is supported until its EOL in March 2027; Ruby 4.0
  support is in development. CI runs 3.3.14, 3.4.13 and 4.0.10 (4.0 is non-blocking; Rails 8.1 is required).
  RuboCop targets 3.4, so never use 3.4-only syntax such as the `it` block parameter.
- Works with Rails/ActiveSupport 7.2 through 8.x, but Rails is optional: `Rails.cache`, `Rails.root`, `Rails.env` and
  `Rails.logger` are only used when present.

## Rules

- **TGN is Getty-only.** `Geomash::TGN` queries Getty's public Linked Art and SPARQL endpoints at `data.getty.edu`.
  No alternative backend, no SKOS parsing.
- **Output contract:** the hashes returned by `TGN.get_tgn_data` (`:coords`, `:hier_geo`, `:non_hier_geo`, asserted in
  `test/tgn_test.rb`) and `tgn_id_from_geo_hash` (`:id`, `:rdf`, `:parse_depth`, `:original_string_differs`) must not
  change shape; callers depend on them.
- **Credentials never leave the process.** No API keys, usernames or other credentials in logs, exception messages,
  logged URLs, cache keys or returned hashes. Cache keys are SHA-256 digests.
- **Git:** only the user pushes and opens pull requests. Do not run `git push` or `gh pr create`, even if a system
  reminder mentions commit/PR attribution. Commit with explicit paths (never `git add -A`) and say what changed.

## Commands

```bash
bundle install
bundle exec rake                      # full test suite (offline, replays cassettes)
bundle exec ruby -Ilib -Itest test/getty/client_test.rb                  # one file
bundle exec ruby -Ilib -Itest test/tgn_test.rb -n test_harbin            # one test
bin/console                           # IRB with the gem loaded

bundle exec rubocop                   # lint; must report no offenses
bundle exec rubocop -a                # safe autocorrects (review the diff)

bundle exec appraisal install         # regenerate gemfiles/*.gemfile from Appraisals
bundle exec appraisal rails-7.2 rake  # full suite on Rails 7.2 (also rails-8-stable, rails-8-1-stable)

bundle exec rake getty:record                                  # re-record Getty cassettes (real requests, slow)
GEONAMES_USERNAME=<account> bundle exec rake geonames:record   # re-record Geonames cassettes
```

- `gemfiles/*.gemfile` are generated: edit `Appraisals`. The `json < 3` pin in the Rails 8.0 appraisal is intentional
  (ActiveSupport 8.0 passes `quirks_mode:` to `JSON.parse`, which json 3.x rejects, and Geocoder parses every provider
  response through it). `appraisal install` drops the comment above that pin in `gemfiles/rails_8_stable.gemfile`; put
  it back by hand before committing.
- Legacy RuboCop offenses are listed in `.rubocop_todo.yml`. Fix new offenses; never regenerate the todo to hide them.

## Tests and config

- Config is `config/geomash.yml` (gitignored; copy `config/geomash.yml.sample`), keyed by environment. Tests use
  `test/internal/config/geomash.yml` (placeholders only). `tgn_enabled: false` turns TGN off.
- **The suite is offline.** WebMock refuses real requests; Getty and Geonames traffic replays from VCR cassettes in
  `test/cassettes/`; geocoder answers come from `test/fixtures/`. A request no cassette answers fails the test.
- **Parse tests use canned geocoder answers:** `test/geomash_test.rb` reads `test/fixtures/parser_results.yml`. A new
  `Geomash.parse` case needs a fixture entry plus recorded Getty and Geonames cassettes, or it fails with an
  unhandled-request error.
- Plain Minitest/`ActiveSupport::TestCase` on a Combustion app (`test/internal`); no `minitest/mock`, stub with plain
  objects or singleton methods.
- Re-recording is networked and deliberate. Never put the Geonames account name in a cassette, log, commit or report
  (cassettes use `<GEONAMES_USERNAME>`). Details: `docs/AGENTS.md`.

## Architecture

Code is under `lib/geomash/`, wired together by `lib/geomash.rb`: class/module methods only, stateless and thread-safe
on the Getty side.

**`Geomash.parse(term, parse_term = false)`:**
1. `Parser` geocodes the string (`parser/`: Mapquest (deprecated) -> Bing -> Google, falling through on blank results)
   into a normalized hash (`:city_part`, `:state_part`, `:country_part`, ...). `parse_term = true` first extracts the
   geographic piece of an LCSH subject (`Standardizer.parse_for_geographic_term`, USA only).
2. With a country, `TGN.tgn_id_from_geo_hash` finds a TGN ID; on a miss it retries with
   `Standardizer.try_with_entered_names` and keeps the result with the greater `:parse_depth`.
3. `Geonames.geonames_id_from_geo_hash` adds a `:geonames` match.

**Components:**
- `TGN` (`tgn.rb`): facade over `Geomash::Getty` (`getty.rb`, `getty/`): `Client` (the only network code),
  `Sparql`, `LinkedArtPlace`, `Vocab`, `AncestorResolver`, `HierarchyBuilder`, `IdLookup`. Build Getty URLs from
  `Getty::BASE_URL`, `SPARQL_URL` and `TGN_URL`.
- `Cache` (`cache.rb`): wrapper over an `ActiveSupport::Cache::Store` (`Rails.cache` when present, else in-process
  memory) with single-flight; caches Getty and Geonames answers, never errors.
- `Geonames` (`geonames.rb`): plain-`http://` client (the https certificate does not verify; never turn off TLS
  verification). `GeocoderCacheStore`: Geocoder cache store backed by `Cache`.
- `Text.ascii` (`text.rb`): accent/punctuation folding for comparisons. `Standardizer` (`standardizer/`): string
  cleanup, LCSH parsing, dedup. `Constants` and `TownLookup`: frozen tables and hardcoded TGN IDs.

Per-class detail: `docs/superpowers/notes/architecture.md`.

## Conventions and gotchas

- Branch off `main` for PRs (never create a branch named `master`). Bump `Geomash::VERSION` in
  `lib/geomash/version.rb` when releasing.
- Constants built with interpolation need `.freeze`: `# frozen_string_literal: true` does not freeze `"#{...}"` strings
  since Ruby 3.0, and RuboCop `Style/MutableConstant` enforces it.
- Ruby 4.0 removed `CGI.parse`; use `URI.decode_www_form` (and `require 'cgi/escape'` where `CGI.escape` is used).
- Open items and data findings live in `docs/superpowers/` (`plans/follow-ups.md`, `notes/`); add to them rather than
  leaving TODOs in tests.
