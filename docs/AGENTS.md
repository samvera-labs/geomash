# Working on Geomash with coding agents

A short guide for anyone (human or agent) making changes here: architecture, code gotchas and tests. `CLAUDE.md` in the
repository root has the overview, ground rules and commands and imports this file; `README.md` is the user
documentation; `CHANGELOG.md` records changes. Design notes and past plans are in `docs/superpowers/` (specs, plans,
`follow-ups.md` for open items, and `notes/` for component-level architecture and findings about external data such as
Getty's SPARQL model). None of the tooling is required: the same rules apply to a person with an editor.

## Architecture

Code is under `lib/geomash/`, wired together by `lib/geomash.rb`: class/module methods only.

`Geomash.parse(term, parse_term = false)` runs three steps:
1. `Parser` geocodes the string (Mapquest (deprecated), Bing, then Google, falling through on blank results) and
   normalizes the answer. `parse_term = true` first extracts the geographic piece of an LCSH subject
   (`Standardizer.parse_for_geographic_term`, USA only).
2. With a country, `TGN.tgn_id_from_geo_hash` finds a TGN ID; on a miss it retries with
   `Standardizer.try_with_entered_names` and keeps the result with the greater `:parse_depth`.
3. `Geonames.geonames_id_from_geo_hash` adds a `:geonames` match.

Components: `TGN` (`tgn.rb`, a facade over `Getty` in `getty.rb` and `getty/`; build Getty URLs from `Getty::BASE_URL`,
`SPARQL_URL` and `TGN_URL`), `Cache`, `Geonames`, `GeocoderCacheStore`, `Text`, `Standardizer`, `Constants` and
`TownLookup`. What each one does is in `docs/superpowers/notes/architecture.md`.

## Code gotchas

- Constants built with interpolation need `.freeze`: `# frozen_string_literal: true` does not freeze `"#{...}"` strings
  since Ruby 3.0, and RuboCop `Style/MutableConstant` enforces it.
- Ruby 4.0 removed `CGI.parse`; use `URI.decode_www_form` (and `require 'cgi/escape'` where `CGI.escape` is used).
- Config is `config/geomash.yml` (gitignored; copy `config/geomash.yml.sample`), keyed by environment; tests use
  `test/internal/config/geomash.yml` (placeholders only). `tgn_enabled: false` turns TGN off.
- Open items and data findings go in `docs/superpowers/` (`plans/follow-ups.md`, `notes/`), not in TODOs in tests.

## Tests

- The suite is offline. WebMock refuses real requests (`disable_net_connect!`); Getty and Geonames traffic is replayed
  from VCR cassettes in `test/cassettes/` (Getty in `tgn*/` and `geomash/`, Geonames in `geonames/`), geocoder answers
  come from `test/fixtures/`. A request no cassette answers fails the test (`with_getty_cassette` /
  `with_geonames_cassette`). Do not make real requests from tests.
- Cassettes are scrubbed of credentials and session headers before being written (`test/support/helpers.rb`), and the
  test app redacts credentials from its log (`test/internal/config/initializers/filter_parameter_logging.rb`).
- **Parse tests use canned geocoder answers.** `test/geomash_test.rb` stubs the Parser from
  `test/fixtures/parser_results.yml` (normalized results keyed by the term given to `Geomash.parse`). A new parse case
  needs a fixture entry plus recorded Getty and Geonames cassettes (`TEST="test/geomash_test.rb"` with both record
  tasks); without both it fails with an unhandled-request error.
- Re-recording is deliberate, slow and throttled. It needs network access, and the `getty:record` and `geonames:record`
  tasks set `GEOMASH_VCR_RECORD=new_episodes` (the default is `none`):

  ```bash
  bundle exec rake getty:record                                  # tgn_test, tgn_lookup_test, geomash_test
  bundle exec rake getty:record TEST="test/tgn_test.rb"          # only the given files
  GEOMASH_RECORD_DELAY=10 bundle exec rake getty:record          # seconds to pause before each real request (default 5)
  GEONAMES_USERNAME=<account> bundle exec rake geonames:record   # default files test/geonames_test.rb test/geomash_test.rb
  ```

  Read `git diff test/cassettes` before committing; recorded files must hold placeholders, never the account name.
- Geonames recording: the task aborts without `GEONAMES_USERNAME`. The account name is stored as
  `<GEONAMES_USERNAME>` in the cassettes (`filter_sensitive_data` in `test/test_helper.rb`), and `with_geonames_cassette`
  makes the code under test use that same name, so cassettes replay with the test config's `test-user` and no env.
  Free accounts are rate limited, so keep real requests few (a fresh cache per test). Recording also makes Ethon write
  the account name into the git-ignored `test/internal/log/test.log`; clear it afterwards.
- Plain Minitest/`ActiveSupport::TestCase` on a Combustion app (`test/internal`), no `minitest/mock` (use plain objects
  or `swap_singleton` from `test/support/helpers.rb`). A test class that defines `setup` or `teardown` calls `super`.
- Before rewriting legacy code, write characterization tests that pin its current output and run them green on the
  old code; then refactor. If an existing expected value would have to change, stop and decide that on purpose.
- RuboCop runs with `rubocop-performance`, `rubocop-minitest` and `rubocop-rake` (`.rubocop.yml`, which carries the
  per-cop rationale). Legacy files that still have offenses are listed in `.rubocop_todo.yml`; new code is not added
  to it. Do not hide offenses by regenerating it; regenerate it only after a file in it has become clean:
  `bundle exec rubocop --auto-gen-config --no-auto-gen-timestamp --auto-gen-only-exclude --exclude-limit 10000`.

## Using several agents

What worked well on this repository:

- Give each task a short brief with the exact values, the files it may touch and the verification commands; keep one
  commit per task.
- Implementers do the work with a mid-tier model. Reviewers use a cheaper model, are read-only, and report findings
  ranked as Critical, Important or Minor, covering performance, security, readability and test quality. They do not
  edit files; a separate implementer applies the fixes, then the gate is run again.
- Run one task at a time per working tree: parallel agents running the suite against the same files give confusing
  results. Read-only reviews of already-committed code can run in parallel.
- Keep a ledger of decisions and deferred items outside the commit history, and move durable decisions into
  `docs/superpowers/` or `docs/superpowers/plans/follow-ups.md`.
