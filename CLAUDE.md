# CLAUDE.md

@docs/AGENTS.md

The imported guide above holds the architecture, code gotchas and test notes (it is also the guide for other coding
agents and for people).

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
  `docs/superpowers/plans/value-changes.md`, the README "Upgrading" section and `CHANGELOG.md`.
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
