# Ruby 3.4 baseline, legacy refactor, pluggable cache: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Geomash 0.6.0 runs warning-free on Ruby 3.4.13 and still supports 3.3. The legacy modules use current Ruby style, the Getty layer is consolidated, and the cache is a thin, pluggable ActiveSupport layer.

**Architecture:** Characterization tests pin the current behaviour first. Then each module is rewritten behind its unchanged public API. Getty identifiers move into one `Getty::Vocab` module. `Geomash::Cache` becomes a pass-through to an `ActiveSupport::Cache::Store` plus a small single-flight guard.

**Tech Stack:** Ruby 3.3/3.4, ActiveSupport 7.2–8.1, Minitest, WebMock, VCR, RuboCop, Appraisal.

**Spec:** `docs/agents/specs/2026-12-09-ruby34-legacy-refactor-design.md` (and the still-binding `2026-12-08-tgn-linked-art-refactor-design.md`).

## Global Constraints

- `required_ruby_version '>= 3.3'`. RuboCop `TargetRubyVersion: 3.4`. Never introduce 3.4-only syntax: no `it` block parameter and nothing else that fails on 3.3.
- On Ruby 3.4, `ruby -W -Ilib -e 'require "geomash"'` prints no warnings.
- The public API stays stable (spec §2.5). Renamed methods get delegating aliases. Constants no longer used by Geomash are kept, frozen, and marked with `deprecate_constant`.
- The output contract is unchanged. Every existing assertion in `test/tgn_test.rb`, `test/tgn_lookup_test.rb`, `test/geomash_test.rb`, `test/standardizer_test.rb`, `test/geonames_test.rb`, `test/parser_test.rb` and `test/town_lookup_test.rb` keeps its expected value.
- No real HTTP. No cassette edits. No credentials. No minitest/mock. Test classes call `super` in setup and teardown. No vulnerability or attack-surface wording in committed files.
- Each task ends green on: `bundle exec rake` (Ruby 3.4.13, the default); `RBENV_VERSION=3.3.14 bundle exec rake` (after a one-time `RBENV_VERSION=3.3.14 bundle install`); `bundle exec appraisal rails-7.2 rake`; `bundle exec appraisal rails-8-stable rake`; and `bundle exec rubocop` with no offenses.
- Commits are allowed (one per task, conventional message, `Co-Authored-By` trailer). Never `git push` or `gh pr create`. Never stage the owner's own `CLAUDE.md` edits, except in Task 7, which edits `CLAUDE.md` itself.
- Do not regenerate `.rubocop_todo.yml` to hide offenses. Regenerate it only after a legacy file is clean, so the file drops out of the todo.

## Review Focus

1. Place names with diacritics or curly apostrophes (`Ma’ākel`, `Hồ Chí Minh`, `Baden-Württemberg`, `Rudolfsheim-Fünfhaus`) fold exactly as stringex did, so standardizer and parser comparisons still match. Pinned in Task 1.
2. Non-Latin terms (`北京`, `Москва`) never fold to identical placeholder strings that compare equal. Pinned in Task 1.
3. Two threads missing the same cold key make one Getty request. A failing leader lets the waiters run their own block, an interrupted leader never wedges the key, and nested fetches of other keys work. Pinned in Task 4, which keeps the existing cache tests.
4. A host app that sets `cache_store` to a `null_store` or `redis_cache_store` name, or passes `Geomash.cache_store = [:file_store, dir]`, gets that store. `cache_enabled: false` still bypasses the cache. Pinned in Task 4.
5. A Getty 3xx pointing at another TGN id returns that place's data. A 3xx anywhere else is not-found, is negatively cached and is never logged as an outage. Pinned in Task 3.

---

### Task 1: Ruby 3.4 baseline and remove stringex

**Files:**
- Create: `lib/geomash/text.rb`, `test/text_test.rb`
- Modify: `geomash.gemspec`, `lib/geomash.rb`, `lib/geomash/parser.rb` (the `to_ascii` call sites only), `lib/geomash/standardizer.rb` (the `to_ascii` call sites only), `.rubocop.yml`, `Gemfile`/`Appraisals` only if needed, `gemfiles/*` (regenerate them; keep the `json < 3` pin and its comment)

**Interfaces:**
- Produces: `Geomash::Text.ascii(string) -> String`. It folds accents and typographic punctuation to ASCII, and is nil-safe (`nil` gives `""`). Later tasks use it wherever a comparison used to call `to_ascii`.

- [ ] **Step 1: Characterization test.** With stringex still installed, write `test/text_test.rb`. For each sample, assert `Geomash::Text.ascii(sample) == expected`, where `expected` is the literal value from `sample.to_ascii` under stringex 2.8.6. Generate the literals once in a scratch script and paste them in as plain strings, so the test does not depend on stringex. Samples: `Ma’ākel`, `Hồ Chí Minh`, `Baden-Württemberg`, `Rudolfsheim-Fünfhaus`, `Montréal`, `São Paulo`, `Kraków`, `Ærøskøbing`, `Straße`, `Zürich`, `Côte d'Ivoire`, `Boston`, `“Quoted”`, `ʻOʻahu`, `Đà Nẵng`. Also add `test_non_latin_strings_do_not_fold_to_equal_placeholders` with `refute_equal Geomash::Text.ascii('北京'), Geomash::Text.ascii('Москва')` and `refute_match(/\A\?+\z/, Geomash::Text.ascii('北京'))`.
- [ ] **Step 2:** Run `bundle exec ruby -Ilib -Itest test/text_test.rb`. Expected: FAIL (`Geomash::Text` is undefined).
- [ ] **Step 3:** Implement `Geomash::Text.ascii`:
  - Unicode NFKD, then drop the `\p{Mn}` combining marks.
  - Apply a small frozen table for the characters NFKD does not decompose (`ß`, `Æ`/`æ`, `Ø`/`ø`, `Đ`/`đ`, `Ł`/`ł`, `Œ`/`œ`, `Þ`/`þ`, curly quotes and apostrophes, `ʻ`, dashes). Extend the table until every stringex literal from Step 1 matches.
  - Leave every other non-ASCII character unchanged. Never turn it into `?`.
  - Replace every `.to_ascii` in `lib/` with `Geomash::Text.ascii(...)`.
  - Remove `require 'stringex'` and the gemspec dependency.
- [ ] **Step 4:** Make Ruby 3.4 clean:
  - Run `bundle exec ruby -W -Ilib -e 'require "geomash"; Geomash::TGN; Geomash::Parser'`. Expected: no output.
  - For each "will no longer be part of the default gems" warning caused by a runtime dependency, add that gem to the gemspec as a runtime dependency (for example `s.add_dependency 'ostruct'`).
  - In `.rubocop.yml`, set `TargetRubyVersion: 3.4`.
  - Disable `Style/ItBlockParameter`, and any other cop whose autocorrect emits syntax Ruby 3.3 rejects. Give each a one-line comment: "3.3 is still supported".
  - Pin `rubocop` to `'~> 1.93.0'` in the gemspec.
  - Run `bundle install` and `bundle exec appraisal install`. Check that the `json < 3` comment is still in `gemfiles/rails_8_stable.gemfile`, and re-add it if it is gone.
- [ ] **Step 5:** Run the Global Constraints verification. Expected: `test/no_rails_load_test.rb` now passes on 3.4, there are no failures on any bundle, and rubocop is clean.
- [ ] **Step 6: Commit** `feat: Ruby 3.4 baseline; replace stringex with Geomash::Text`.

### Task 2: `Getty::Vocab` and Getty consolidation

**Files:**
- Create: `lib/geomash/getty/vocab.rb`, `test/getty/vocab_test.rb`
- Delete: `lib/geomash/getty/place_type_map.rb` (absorbed). Its test, `test/getty/place_type_map_test.rb`, moves into `vocab_test.rb` with the same assertions.
- Modify: `lib/geomash/getty.rb`, `lib/geomash/getty/{linked_art_place,sparql,ancestor_resolver,id_lookup,hierarchy_builder,client}.rb`, `lib/geomash/tgn.rb`, and the tests that reference `PlaceTypeMap` or moved constants

**Interfaces:**
- Produces, in `Geomash::Getty::Vocab`:
  - Named AAT id constants, one definition each: `PREFERRED_TERM`, `PLACE_TYPES`, `PREFERRED_PLACE_TYPE`, `PREFERRED_PARENT`, `ENGLISH`, `PINYIN`, `WORLD_FACET`, `HIERARCHY_ROOT`, `NATIONAL_DISTRICT`, and the place-type id lists used by `IdLookup`.
  - `Vocab.tgn_id(uri) -> String|nil` and `Vocab.aat_id(uri) -> String|nil`.
  - `Vocab.numeric_id?(value) -> Boolean`.
  - `Vocab.place_url(id) -> String` (`https://data.getty.edu/vocab/tgn/<id>`).
  - `Vocab.hier_key(type_id, label = nil) -> Symbol|nil` (the old `PlaceTypeMap` lookup, including the District of Columbia rule).
  - `Vocab.top_type?(type_id) -> Boolean` (World facet or hierarchy root).

- [ ] **Step 1:** Write `test/getty/vocab_test.rb`. Port every `place_type_map_test` assertion to `Vocab.hier_key`. Add one test per helper:
  - `tgn_id('https://data.getty.edu/vocab/tgn/7013445') == '7013445'`, and `tgn_id('x')` is nil.
  - `aat_id` in the same form.
  - `numeric_id?('12')` is true; `numeric_id?('1 2')` and `numeric_id?(nil)` are false.
  - `place_url('1')`.
  - `top_type?('300386699')` and `top_type?('300387516')` are true.
- [ ] **Step 2:** Run it. Expected: FAIL.
- [ ] **Step 3:** Implement `Vocab`. Replace every duplicate in the files listed above with `Vocab` calls. Make every remaining file-local constant that nothing outside the file uses `private_constant`. Delete `place_type_map.rb`.
  - Merge or inline any other Getty helper class only when it is under 40 lines and used by exactly one other class. Record what was merged, and why, in the commit body.
  - Check: `grep -rnE "3004|3003|3001|/tgn/\(|/aat/\(" lib/geomash/getty lib/geomash/tgn.rb | grep -v vocab.rb` finds nothing.
- [ ] **Step 4:** Run the Global Constraints verification. The cassette-backed tests must pass unchanged, and the cassette-miss guard must stay green.
- [ ] **Step 5: Commit** `refactor: consolidate Getty identifiers into Getty::Vocab`.

### Task 3: Getty redirect handling

**Files:** Modify `lib/geomash/getty/client.rb`. Test: `test/getty/client_test.rb`.

- [ ] **Step 1:** Write the tests (WebMock stubs):
  - `test_redirect_to_another_tgn_place_is_followed_once`: GET `/tgn/1` returns 301 with `Location: https://data.getty.edu/vocab/tgn/2`, and GET `/tgn/2` returns 200 with a document. `get_place('1')` returns the document, and exactly 2 requests are made.
  - `test_redirect_elsewhere_is_not_found_and_negatively_cached`: `Location: https://example.test/x` raises `NotFoundError`. The second call makes no request.
  - `test_redirect_chain_is_not_followed_twice`: 1 → 2 → 3 raises `NotFoundError`.
  - `test_redirect_is_never_logged_as_unavailable`: a logger stub receives no `warn`.
  - `test_sparql_redirect_is_not_found`: a POST answered with 3xx raises `NotFoundError`, and only one request is made.
- [ ] **Step 2:** Run them. Expected: FAIL.
- [ ] **Step 3:** Implement. Keep `followlocation: false`, handle 3xx in code, and resolve the target with `Vocab.tgn_id`. Follow only a target that `Vocab.place_url` would produce. The redirected document is cached under the requested id.
- [ ] **Step 4:** Run the Global Constraints verification.
- [ ] **Step 5: Commit** `fix: follow Getty TGN id redirects once; other 3xx are not-found`.

### Task 4: Pluggable cache with a minimal single-flight guard

**Files:** Modify `lib/geomash/cache.rb`, `lib/geomash/geocoder_cache_store.rb` (only if its use of `Cache` changes), `config/geomash.yml.sample`, `README.md` (the caching section). Tests: `test/cache_test.rb`, `test/geocoder_cache_store_test.rb`.

**Interfaces:**
- Unchanged public API: `Geomash::Cache.fetch(namespace, *parts, ttl:, empty:, &)`, `read`, `write`, `delete`, `key`, `store`, `enabled?`, `default_ttl`, `empty_ttl`, `Geomash.cache_store=`.
- New: `Geomash.cache_store=` also accepts an `ActiveSupport::Cache.lookup_store` argument (a Symbol, or an Array of a Symbol plus options). Config `cache_store` accepts a store name (`memory`/`memory_store`, `null_store`, `file_store`, `redis_cache_store`, `mem_cache_store`). The `memory_store` default stays bounded at 32 MB.

- [ ] **Step 1:** Keep every existing `test/cache_test.rb` behaviour test: leader/waiter coalescing, leader failure, nested fetch, interrupt safety, NullStore, `cache_enabled: false` and key format. Delete only the tests that reach into `KeyLocks` internals (`@guard`, `@slots`), and replace each one with an equivalent behaviour test through `Cache.fetch`. Add:
  - `test_cache_store_accepts_lookup_store_arguments`: `Geomash.cache_store = :null_store` gives a NullStore, and `[:memory_store, { size: 1024 }]` gives a MemoryStore.
  - `test_config_cache_store_name_selects_the_store`: `null_store` and `memory` (via `swap_singleton` on `Geomash.config`).
  - `test_an_unknown_store_name_raises_a_clear_error`: the message names the setting, not any value from the config.
- [ ] **Step 2:** Run them. Expected: the new tests FAIL and the existing ones PASS.
- [ ] **Step 3:** Rewrite `cache.rb`:
  - The store is resolved through `ActiveSupport::Cache.lookup_store`.
  - `fetch` delegates to `store.fetch(key, expires_in:, race_condition_ttl:, skip_nil: true)`.
  - The single-flight guard is one small private class of about 30 lines. One leader per key runs the block. Waiters block until the leader finishes, then call `store.fetch` themselves. If the leader failed, they run their own block. The guard is safe against `Thread#raise` (`Thread.handle_interrupt`), and its per-key entries are removed when the leader finishes.
  - Target size: `cache.rb` ≤ 130 lines.
  - Document the store options in the sample config and the README.
- [ ] **Step 4:** Run the Global Constraints verification. Also run `test/cache_test.rb` 5 times in a row (`for i in 1 2 3 4 5; do bundle exec ruby -Ilib -Itest test/cache_test.rb || break; done`). Expected: all pass.
- [ ] **Step 5: Commit** `refactor: Geomash::Cache as a thin pluggable ActiveSupport store with single-flight`.

### Task 5: Constants and TownLookup

**Files:** Modify `lib/geomash/constants.rb`, `lib/geomash/town_lookup.rb`. Test: `test/constants_test.rb` (new), `test/town_lookup_test.rb`.

- [ ] **Step 1:** Characterization tests:
  - `STATE_ABBR`, `JUNK_TERMS`, `COUNTRY_TGN_LOOKUP` and `STATE_TOWN_TGN_IDS` keep the same keys, values and value classes. Compare against a SHA-256 of `Marshal.dump` of each, computed on the current code and pasted in as literals.
  - Every constant is deeply frozen.
  - `TownLookup.state_town_lookup` keeps its current answers: copy the existing test cases, and add `('MA', 'East Boston')` versus `('MA', 'Boston')` (longest match wins), an unknown state, which returns nil, and a nil or blank string, which returns nil without raising.
- [ ] **Step 2:** Run them on the current code. Expected: the frozen and nil-safety tests FAIL and the rest PASS.
- [ ] **Step 3:** Rewrite:
  - Literal frozen hashes and arrays with modern hash syntax. `Constants` becomes a `module` if `grep -rn "Constants.new" .` finds nothing.
  - Constants Geomash no longer uses (for example `COUNTRY_TGN_LOOKUP`, if `grep` shows no reader in `lib/`) get `deprecate_constant` with a comment.
  - `TownLookup.state_town_lookup` becomes a `max_by` over the matches, nil-safe for an unknown state or a blank string.
  - Regenerate `.rubocop_todo.yml` if these files are now clean.
- [ ] **Step 4:** Run the Global Constraints verification.
- [ ] **Step 5: Commit** `refactor: modernize Constants and TownLookup`.

### Task 6: Standardizer and Geonames

**Files:** Modify `lib/geomash/standardizer.rb` and `lib/geomash/geonames.rb`. Tests: `test/standardizer_test.rb` (extend it), `test/geonames_test.rb`.

- [ ] **Step 1: Characterization tests**, recorded on the current code before any change.
  - **Standardizer:** for each public method, add 4–6 representative inputs with their current outputs as literals: `parse_for_geographic_term`, `standardize_geographic_term`, `dedup_geo` (both modes), `parsed_and_original_check`, `LCSHize`, `try_with_entered_names`.
  - **New behaviour, failing today:**
    - `strip_value(5) == '5'` and `strip_value(5.0) == '5'`.
    - `strip_value(nil)` keeps whatever the current code returns.
    - `utf8Encode('<b>Bo&amp;ston</b>\n') == 'Bo&ston'`, with no `ActionView` constant referenced (assert `Geomash::Standardizer.method(:utf8Encode).source_location` and `grep` in the test, or simply run it in a subprocess without Rails, as in `test/no_rails_load_test.rb`).
  - **Geonames:** the existing canned-XML tests stay. Add a test that the request query is built with `URI.encode_www_form` semantics, so a term with `&` or a space is encoded, and that the username never appears in any logged or raised text.
- [ ] **Step 2:** Run them. Expected: only the new-behaviour tests FAIL.
- [ ] **Step 3:** Rewrite both modules in current Ruby style:
  - Small private helpers, guard clauses, `case`/`in` where clearer, no `self.` noise.
  - `Integer`/`Float` instead of `Fixnum`.
  - `Nokogiri::HTML5.fragment(...).text` (or an equivalent) instead of `ActionView` full_sanitizer, plus `HTMLEntities` decoding.
  - Geonames builds its params with Typhoeus `params:`, not string concatenation, and keeps its `http://api.geonames.org` endpoints.
  - All public method names and arities stay. Snake-case aliases are allowed (`lcshize` for `LCSHize`, `utf8_encode` for `utf8Encode`), with the old names delegating.
  - Regenerate `.rubocop_todo.yml` so these files drop out of it.
- [ ] **Step 4:** Run the Global Constraints verification.
- [ ] **Step 5: Commit** `refactor: modernize Standardizer and Geonames; drop Fixnum and ActionView`.

### Task 7: Docs and final verification

**Files:** Modify `README.md`, `CLAUDE.md` (the Architecture and Commands sections: `Getty::Vocab`, `Geomash::Text`, cache store options, Ruby 3.4 default/3.3 supported, no stringex), `docs/agents/plans/value-changes.md` (only if any value changed, which should be none), `CONTRIBUTING.md` (Ruby versions).

- [ ] **Step 1:** Update the docs to match the code.
- [ ] **Step 2:** Final checks:
  - `grep -rn "stringex\|to_ascii\|Fixnum\|ActionView\|PlaceTypeMap\|KeyLocks" lib test README.md CLAUDE.md` finds nothing.
  - `ruby -W` load on 3.4 is clean.
  - The Global Constraints verification passes on every bundle and on Ruby 3.3.
  - Also run `bundle exec appraisal rails-8-1-stable rake`.
- [ ] **Step 3: Commit** `docs: Ruby 3.4, Getty::Vocab, pluggable cache`.
