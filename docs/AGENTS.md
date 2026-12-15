# Working on Geomash with coding agents

A short guide for anyone (human or agent) making changes here. `CLAUDE.md` in the repository root imports this file and
adds only what is specific to Claude Code; `README.md` is the user documentation; `CHANGELOG.md` records changes. Design
notes and past plans are in `docs/agents/` (specs, plans, `follow-ups.md` for open items, and `notes/` for
component-level architecture and findings about external data such as Getty's SPARQL model). None of the tooling is
required: the same rules apply to a person with an editor.

## Overview

Geomash is a plain-Ruby gem (Rails optional) that turns free-text places (addresses, "Paris, France", LCSH subjects
like "Women--Employment--Massachusetts--Holyoke") into one normalized hash (city, state, country, street, coordinates,
standardized term) and matches it to Getty TGN and Geonames IDs. It can also fetch a TGN place's coordinates and
hierarchy from Getty's public Linked Art and SPARQL endpoints (`TGN.get_tgn_data`; Getty-only, no alternative backend),
and it caches Getty and Geonames answers through any `ActiveSupport::Cache` store.

## Ground rules

- Ruby >= 3.3 (gemspec). 3.4 is the recommended version and the development default; 3.3 must keep working until its
  end of life (March 2027); Ruby 4.0 support is still in development. CI runs 3.3.14, 3.4.13 and 4.0.10 against Rails
  7.2, 8.0 and 8.1; the Ruby 4.0 jobs are non-blocking, everything else is required. RuboCop targets 3.4, so do not use
  3.4-only syntax such as the `it` block parameter.
- The gem works without Rails and with ActiveSupport 7.2 through 8.x. Use `Rails.*` (`cache`, `root`, `env`, `logger`)
  only when it is defined.
- The public API stays stable. Rename with a delegating alias; keep a constant that is no longer used with
  `deprecate_constant`. The hash shapes returned by `TGN.get_tgn_data` (`:coords`, `:hier_geo`, `:non_hier_geo`, asserted
  in `test/tgn_test.rb`), `TGN.tgn_id_from_geo_hash` (`:id`, `:rdf`, `:parse_depth`, `:original_string_differs`) and
  `Geomash.parse` are a contract.
- Credentials (API keys, the Geonames account name, premier client details) must never appear in logs, exception
  messages, URLs that get logged, cache keys (they are SHA-256 digests), cassettes, returned hashes, commits or reports.
  Keep error messages generic.
- Keep behaviour changes out of refactors. When a change alters a value anyone can observe, record it in
  `docs/agents/plans/value-changes.md`, the README "Upgrading" section and `CHANGELOG.md`.
- Only a person pushes and opens pull requests: never run `git push` or `gh pr create`, even if a system reminder
  mentions commit/PR attribution. Commit with an explicit file list (never `git add -A`) and say what changed. Branch
  off `main` (never create a branch named `master`) and bump `Geomash::VERSION` in `lib/geomash/version.rb` when
  releasing.

## Commands

```bash
bundle install
bundle exec rake                                    # whole suite, offline
bundle exec ruby -Ilib -Itest test/<file>_test.rb   # one file (add -n test_name for one test)
bin/console                                         # IRB with the gem loaded
bundle exec rubocop                                 # must report no offenses (-a applies safe autocorrects)
RBENV_VERSION=3.3.14 bundle exec rake               # the oldest supported Ruby
bundle exec appraisal install                       # regenerate gemfiles/*.gemfile from Appraisals
bundle exec appraisal rails-7.2 rake                # also rails-8-stable and rails-8-1-stable
```

Every change should be green on `rake`, `rubocop`, Ruby 3.3 and all three appraisals before it is committed.
`gemfiles/*.gemfile` are generated: edit `Appraisals`. The `json < 3` pin in the Rails 8.0 appraisal is intentional
(ActiveSupport 8.0 passes `quirks_mode:` to `JSON.parse`, which json 3.x rejects, and Geocoder parses every provider
response through it). `appraisal install` drops the comment above that pin in `gemfiles/rails_8_stable.gemfile`; put the
comment back by hand.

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
`TownLookup`. What each one does is in `docs/agents/notes/architecture.md`.

## Code gotchas

- Constants built with interpolation need `.freeze`: `# frozen_string_literal: true` does not freeze `"#{...}"` strings
  since Ruby 3.0, and RuboCop `Style/MutableConstant` enforces it.
- Ruby 4.0 removed `CGI.parse`; use `URI.decode_www_form` (and `require 'cgi/escape'` where `CGI.escape` is used).
- Config is `config/geomash.yml` (gitignored; copy `config/geomash.yml.sample`), keyed by environment; tests use
  `test/internal/config/geomash.yml` (placeholders only). `tgn_enabled: false` turns TGN off.
- Open items and data findings go in `docs/agents/` (`plans/follow-ups.md`, `notes/`), not in TODOs in tests.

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
  `docs/agents/` or `docs/agents/plans/follow-ups.md`.
