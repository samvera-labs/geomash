# Working on Geomash with coding agents

A short guide for anyone (human or agent) making changes here. `CLAUDE.md` in the repository root has the
architecture and the full command list; `README.md` is the user documentation; `CHANGELOG.md` records changes.
Design notes and past plans are in `docs/superpowers/` (specs, plans, `follow-ups.md` for open items, and `notes/` for
findings about external data such as Getty's SPARQL model). None of the
tooling is required: the same rules apply to a person with an editor.

## Ground rules

- Ruby 3.4 is the recommended version and the development default. Ruby 3.3 must keep working until its end of life
  (March 2027); Ruby 4.0 support is still in development (CI runs it, non-blocking). RuboCop targets 3.4, so do not use 3.4-only
  syntax such as the `it` block parameter.
- The gem works without Rails and with ActiveSupport 7.2 through 8.x. Use `Rails.*` only when it is defined.
- The public API stays stable. Rename with a delegating alias; keep a constant that is no longer used with
  `deprecate_constant`. The hash shapes returned by `TGN.get_tgn_data`, `TGN.tgn_id_from_geo_hash` and
  `Geomash.parse` are a contract.
- Credentials (API keys, the Geonames account name, premier client details) must never appear in logs, exception
  messages, cache keys, cassettes, returned hashes, commits or reports. Keep error messages generic.
- Keep behaviour changes out of refactors. When a change alters a value anyone can observe, record it in
  `docs/superpowers/plans/value-changes.md`, the README "Upgrading" section and `CHANGELOG.md`.

## Commands

```bash
bundle exec rake                                    # whole suite, offline
bundle exec ruby -Ilib -Itest test/<file>_test.rb   # one file (add -n test_name for one test)
bundle exec rubocop                                 # must report no offenses
RBENV_VERSION=3.3.14 bundle exec rake               # the oldest supported Ruby
bundle exec appraisal rails-7.2 rake                # also rails-8-stable and rails-8-1-stable
```

Every change should be green on all of these before it is committed. `appraisal install` regenerates
`gemfiles/*.gemfile` and drops the comment above the `json < 3` pin in `gemfiles/rails_8_stable.gemfile`; put the
comment back by hand.

## Tests

- The suite is offline. WebMock refuses real requests; Getty and Geonames traffic is replayed from VCR cassettes in
  `test/cassettes/`, geocoder answers come from `test/fixtures/`. Do not make real requests from tests.
- Re-recording is deliberate, slow and throttled: `rake getty:record`, and
  `GEONAMES_USERNAME=<account> rake geonames:record`. Read the cassette diff before committing; recorded files must
  hold placeholders, never the account name.
- Plain Minitest/`ActiveSupport::TestCase`, no `minitest/mock` (use plain objects or `swap_singleton` from
  `test/support/helpers.rb`). A test class that defines `setup` or `teardown` calls `super`.
- Before rewriting legacy code, write characterization tests that pin its current output and run them green on the
  old code; then refactor. If an existing expected value would have to change, stop and decide that on purpose.
- Do not hide RuboCop offenses by regenerating `.rubocop_todo.yml`; regenerate it only after a file in it has become
  clean (the command is in `CLAUDE.md`).

## Using several agents

What worked well on this repository:

- Give each task a short brief with the exact values, the files it may touch and the verification commands; keep one
  commit per task with an explicit file list (never `git add -A`).
- Implementers do the work with a mid-tier model. Reviewers use a cheaper model, are read-only, and report findings
  ranked as Critical, Important or Minor, covering performance, security, readability and test quality. They do not
  edit files; a separate implementer applies the fixes, then the gate is run again.
- Run one task at a time per working tree: parallel agents running the suite against the same files give confusing
  results. Read-only reviews of already-committed code can run in parallel.
- Keep a ledger of decisions and deferred items outside the commit history, and move durable decisions into
  `docs/superpowers/` or `docs/superpowers/plans/follow-ups.md`.
- Only a person pushes and opens pull requests.
