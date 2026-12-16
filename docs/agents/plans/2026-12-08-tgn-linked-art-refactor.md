# Geomash TGN Linked Art Refactor Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `Geomash::TGN` work against Getty's Linked Art / SPARQL service with an unchanged output shape, rebuild caching on `Rails.cache`, remove Blazegraph, add RuboCop, and ship CI on a Rails 7.2 / 8.0 / 8.1 matrix.

**Architecture:** `TGN` becomes a thin facade over small classes in `lib/geomash/getty/` (client, SPARQL builders, Linked Art parser, place-type map, ancestor resolver, hierarchy builder, ID lookup). One place document GET plus one SPARQL POST per `get_tgn_data` call (approach A), with a bounded `part_of` walk as fallback (approach B). All Getty traffic goes through `Getty::Client`, which owns thread-safe retries and caching via `Geomash::Cache`.

**Tech Stack:** Ruby >= 3.3, ActiveSupport 7.2 to 8.1 (Rails optional), Typhoeus, Minitest (5.27 on Rails 7.2, 6.x elsewhere), Combustion, Appraisal, WebMock, VCR, RuboCop.

**Spec:** `docs/agents/specs/2026-12-08-tgn-linked-art-refactor-design.md` (read it first; section 9 holds the owner's decisions).

## Global Constraints

- **Git:** the assistant never runs `git commit`, `git push` or `gh pr create`. Every task ends with a "Checkpoint" step: run the task's tests and leave changes in the working tree. The owner commits.
- Ruby `>= 3.3`; ActiveSupport `>= 7.2`; Rails optional (gem must still load without it).
- **Required green for release:** Rails 7.2.4 (`gemfiles/rails_7.2.gemfile`) and 8.0.5.x (`gemfiles/rails_8_stable.gemfile`). Rails 8.1 (`gemfiles/rails_8_1_stable.gemfile`) runs but is non-blocking.
- Getty place documents: `GET https://data.getty.edu/vocab/tgn/<id>`, JSON-LD, GET only. SPARQL: `POST https://data.getty.edu/vocab/sparql` only, `Accept: application/sparql-results+json`. No SKOS predicates, prefixes or `Accept-Profile` headers anywhere.
- Output of `get_tgn_data`: top-level keys `:coords` (`:latitude`, `:longitude`, `:combined`, all strings), `:hier_geo`, `:non_hier_geo` (`:value`, `:qualifier`); `nil` where `nil` today. Values may change to Getty's current data (list each changed assertion for the owner). Only `:hier_geo` keys may vary, and only from: `city city_section continent country province region state territory county island area`.
- `tgn_id_from_geo_hash` keeps returning `:id`, `:rdf`, `:parse_depth`, `:original_string_differs` and targets the same TGN IDs the tests expect today; unmatched cases are reported, not dropped.
- No credentials in tests, cassettes, fixtures, logs, exception messages, cache keys, docs or CI. Test config uses obvious dummy values only. Keep `docs/agents/` free of credentials.
- No mutable class-level state in new code; retry state is local to each call.
- Be gentle with Getty: only the recording task makes real requests, one at a time with a pause (default 5 s), never in a loop without a pause.
- Tests must pass on Minitest 5.27 and 6.x: do not use `minitest/mock` (`stub`); use `ActiveSupport::Testing::MethodCallAssertions` or plain singleton-method swaps via `test/support/helpers.rb`.
- Version bump to `0.6.0` in `lib/geomash/version.rb`.

## Review Focus

Failure modes the spec implies that no single task's happy path covers (each has a test in the owning task):

1. Getty answers 429/503 repeatedly, or a place does not exist (404): `get_tgn_data` returns `nil` (legacy behavior) and never raises or hangs; `tgn_id_from_geo_hash` returns `nil`; failures are never cached. (Tasks 4, 7, 8)
2. Places with no parent or no English label: World / continent (empty ancestors), a place whose only label is non-English or pinyin. (Tasks 5, 7)
3. Search strings with quotes, backslashes, regex characters, accents or apostrophes ("O'Fallon", "Hồ Chí Minh", `a"b`) must produce a valid query and match literally. (Tasks 6, 8)
4. Blank, padded or non-numeric TGN ids (`' 7013445 '`, `''`, `nil`, `'invalid_identifier'`): trimmed, or `nil` with zero requests. (Task 7)
5. Many threads asking for the same uncached place at once: one upstream fetch, no shared-state corruption, `NullStore` and `MemoryStore` both work. (Tasks 3, 4)

## File Structure

| File | Responsibility |
|---|---|
| `lib/geomash/cache.rb` (new) | Store selection, key building, `fetch` with TTLs |
| `lib/geomash/getty.rb` (new) | Requires the `getty/` files, defines `Geomash::Getty::Error` |
| `lib/geomash/getty/client.rb` (new) | Only network code: `get_place`, `sparql`, retries, caching |
| `lib/geomash/getty/sparql.rb` (new) | Literal escaping, prefixes, query builders |
| `lib/geomash/getty/linked_art_place.rb` (new) | Reads one place document |
| `lib/geomash/getty/place_type_map.rb` (new) | AAT id to `hier_geo` key table |
| `lib/geomash/getty/ancestor_resolver.rb` (new) | Ancestors via SPARQL, fallback via `part_of` walk |
| `lib/geomash/getty/hierarchy_builder.rb` (new) | Builds the `get_tgn_data` hash |
| `lib/geomash/getty/id_lookup.rb` (new) | Country, state, city, neighborhood search |
| `lib/geomash/geocoder_cache_store.rb` (new) | Geocoder store backed by `Geomash::Cache` |
| `lib/geomash/tgn.rb` (rewrite) | Facade: `tgn_enabled?`, `tgn_enabled`, `get_tgn_data`, `tgn_id_from_geo_hash` |
| `lib/geomash/autoexpire_cache_*.rb` (delete) | Replaced by the above |
| `test/support/helpers.rb`, `test/fixtures/**`, `test/cassettes/**` (new) | Harness, trimmed fixtures, recorded Getty traffic |
| `.rubocop.yml`, `.rubocop_todo.yml`, `.github/workflows/ci.yml` (new) | Lint and CI |

---

### Task 1: Test harness (WebMock, VCR, committed test config)

**Files:**
- Modify: `geomash.gemspec` (dev deps `webmock`, `vcr`), `.gitignore`, `test/test_helper.rb`, `Rakefile`
- Create: `test/internal/config/geomash.yml`, `test/support/helpers.rb`, `test/harness_test.rb`

**Interfaces:**
- Produces: `with_getty_cassette(name) { }` (test helper; cassette file `test/cassettes/<name>.yml`); `swap_singleton(obj, method_name, callable) { }` (restores afterwards); constant `GETTY_FIXTURE_DIR = 'test/fixtures/getty'`; env `GEOMASH_VCR_RECORD` (default unset means `:none`), `GEOMASH_RECORD_DELAY` (seconds, default 5, applied before every real request when recording).

- [ ] **Step 1: Write failing test** `test/harness_test.rb`: `test_unrecorded_http_is_blocked` asserts `Typhoeus.get('https://data.getty.edu/vocab/tgn/1')` raises `WebMock::NetConnectNotAllowedError` (or the VCR equivalent); `test_test_config_has_no_real_credentials` asserts `Geomash.config[:geonames_username]` and `Geomash.config[:mapquest_key]` are in `%w[test-user test-key]`-style dummy values (assert they start with `test-`) and `Geomash.config[:tgn_enabled] == true`.
- [ ] **Step 2:** Run `bundle exec ruby -Ilib -Itest test/harness_test.rb`. Expected: FAIL (webmock/vcr not installed, no config).
- [ ] **Step 3:** Add `webmock` and `vcr` to the gemspec development dependencies, `bundle install`. In `.gitignore` add `!test/internal/config/geomash.yml` after the `geomash.yml` line. Create `test/internal/config/geomash.yml` with `test:` env, `tgn_enabled: true`, keys prefixed `test-`, `parser_cache_enabled: false`, no `blazegraph`.
- [ ] **Step 4:** In `test/test_helper.rb` require `webmock/minitest` and `vcr`; `WebMock.disable_net_connect!`; `VCR.configure`: `cassette_library_dir = 'test/cassettes'`, `hook_into :webmock`, default `record: (ENV['GEOMASH_VCR_RECORD'] || 'none').to_sym`, `match_requests_on [:method, :uri, :body]`, `before_http_request(:real?)` sleeping `ENV.fetch('GEOMASH_RECORD_DELAY', 5).to_f`. Implement the helpers in `test/support/helpers.rb` and include them in `ActiveSupport::TestCase`.
- [ ] **Step 5:** Add Rake task `getty:record` in `Rakefile` that sets `GEOMASH_VCR_RECORD=new_episodes` and runs `test/tgn_test.rb` and `test/geomash_test.rb` (used in Tasks 7 and 8).
- [ ] **Step 6:** Run the harness test. Expected: PASS.
- [ ] **Step 7: Checkpoint:** `bundle exec rake test` still loads (other tests may fail; that is expected until later tasks). Leave changes uncommitted.

---

### Task 2: `tgn_enabled?`

**Files:**
- Modify: `lib/geomash/tgn.rb` (only `tgn_enabled`, the two guard lines), `config/geomash.yml.sample`, `README.md` (note only)
- Test: `test/tgn_enabled_test.rb`

**Interfaces:**
- Produces: `Geomash::TGN.tgn_enabled? -> true|false` (false only when config value is `false`); `Geomash::TGN.tgn_enabled` kept as alias of `tgn_enabled?`.

- [ ] **Step 1: Write failing tests**: `test_enabled_when_config_true`, `test_enabled_when_key_absent` (config without the key), `test_disabled_when_config_false`, `test_tgn_enabled_alias_matches`. Swap `Geomash.config` with `swap_singleton` to return an indifferent-access hash.
- [ ] **Step 2:** Run `bundle exec ruby -Ilib -Itest test/tgn_enabled_test.rb`. Expected: FAIL (`tgn_enabled?` undefined / `|| true`).
- [ ] **Step 3:** Implement `tgn_enabled?` as `Geomash.config.fetch(:tgn_enabled, true) != false`; `alias_method`-style class alias for `tgn_enabled`; replace both `Geomash::TGN.tgn_enabled != true` guards with `return unless tgn_enabled?`.
- [ ] **Step 4:** In `test/tgn_test.rb` and `test/geomash_test.rb` remove every `if Geomash::TGN.tgn_enabled == true` modifier (and the enclosing `if` in `tgn_test.rb`); the test config pins TGN on. Update README/sample comment: `false` disables TGN lookups.
- [ ] **Step 5:** Run the new test. Expected: PASS.
- [ ] **Step 6: Checkpoint.**

---

### Task 3: `Geomash::Cache`

**Files:**
- Create: `lib/geomash/cache.rb`, `test/cache_test.rb`
- Modify: `lib/geomash.rb` (require), `config/geomash.yml.sample` (`cache_enabled`, `cache_ttl`, `cache_empty_ttl`, `cache_store`)

**Interfaces:**
- Produces:
  - `Geomash::Cache.store -> ActiveSupport::Cache::Store` (Rails loaded: `Rails.cache` as configured, `NullStore` respected; otherwise a process-wide bounded `MemoryStore`; `Geomash.cache_store = store` overrides; config `cache_store: memory` forces the memory store).
  - `Geomash::Cache.key(namespace, *parts) -> String` = `"geomash/v1/#{namespace}/#{sha256_hex(parts joined by \0)}"`.
  - `Geomash::Cache.fetch(namespace, *parts, ttl: Geomash::Cache.default_ttl, empty: ->(v){ false }) { ... } -> value`. Block value is stored only when the block returns without raising and the value is not `nil`; when `empty.call(value)` is true it is stored with `Geomash::Cache.empty_ttl`. Uses `store.fetch(key, expires_in:, race_condition_ttl: 10, compress: true)`. When `cache_enabled` is `false`, just calls the block.
  - `Geomash::Cache.default_ttl` (config `cache_ttl`, default 604_800), `.empty_ttl` (config `cache_empty_ttl`, default 3_600).

- [ ] **Step 1: Write failing tests** (use an explicit `MemoryStore` via `Geomash.cache_store=`, reset in `teardown`): `test_key_is_namespaced_and_hashed_and_hides_inputs` (key contains neither a sample `"secret-token"` part nor `?`), `test_fetch_runs_block_once_for_same_parts`, `test_nil_result_is_not_cached`, `test_exception_is_not_cached` (block raises, next call runs block again), `test_empty_result_uses_short_ttl` (assert expiry via `store.read(key)` after `travel`), `test_null_store_is_respected_block_runs_each_time`, `test_disabled_by_config_skips_store`, `test_without_rails_falls_back_to_memory_store` (swap `Geomash.rails_cache` seam to return nil), `test_concurrent_fetch_single_upstream_call` (10 threads call `fetch` for one key; the block sleeps 0.05 s and increments a counter guarded by a `Mutex`; assert the counter is 1 or, if the store cannot guarantee it, that every thread received the same value and the counter is at most 2).
- [ ] **Step 2:** Run `bundle exec ruby -Ilib -Itest test/cache_test.rb`. Expected: FAIL.
- [ ] **Step 3:** Implement the module in `lib/geomash/cache.rb` with `Geomash.cache_store=` / `Geomash.rails_cache` seams in the module (`rails_cache` returns `Rails.cache` only when `defined?(Rails) && Rails.respond_to?(:cache)`). The fallback `MemoryStore` is created once under a `Mutex`. A cached "no value" marker is not needed: only `empty` values and non-nil values are written.
- [ ] **Step 4:** Run the test. Expected: PASS.
- [ ] **Step 5: Checkpoint.**

---

### Task 4: `Getty::Client` (transport, thread-safe retries, caching)

**Files:**
- Create: `lib/geomash/getty.rb`, `lib/geomash/getty/client.rb`, `test/getty/client_test.rb`
- Modify: `lib/geomash.rb` (require `geomash/getty`; add `Geomash.logger`)

**Interfaces:**
- Consumes: `Geomash::Cache.fetch` (Task 3).
- Produces:
  - `Geomash::Getty::Error < StandardError`; `Geomash::Getty::UnavailableError < Error` (retries exhausted or non-retryable server failure); `Geomash::Getty::NotFoundError < Error`.
  - `Geomash::Getty::Client.get_place(tgn_id, sleeper: DEFAULT_SLEEPER) -> Hash` (parsed JSON-LD). `GET https://data.getty.edu/vocab/tgn/<id>` with `Accept: application/ld+json`. Raises `NotFoundError` on 404.
  - `Geomash::Getty::Client.sparql(query, sleeper: DEFAULT_SLEEPER) -> Hash` (parsed `application/sparql-results+json`; `POST https://data.getty.edu/vocab/sparql`, form field `query`).
  - Constants: `PLACE_URL`, `SPARQL_URL`, `MAX_ATTEMPTS = 3`, `BASE_DELAY = 0.5`, `MAX_DELAY = 8.0`, `TIME_BUDGET = 30.0`, `TIMEOUT = 20`, `DEFAULT_SLEEPER = ->(seconds) { Kernel.sleep(seconds) }`.
  - Cache namespaces `'getty/place'` (parts: id) and `'getty/sparql'` (parts: query). A SPARQL result with empty `results.bindings` is cached with the empty TTL.
  - `Geomash.logger -> Logger|nil` (`Rails.logger` when present).

- [ ] **Step 1: Write failing tests** with WebMock stubs (no VCR): `test_get_place_returns_parsed_json_and_sends_ld_json_accept`, `test_sparql_posts_query_form_field_and_accepts_results_json`, `test_404_raises_not_found_and_is_not_retried`, `test_503_then_200_retries_and_succeeds` (assert 2 requests and the recorded sleeper delay within `0.0..MAX_DELAY`), `test_retry_after_header_is_honored_up_to_max_delay`, `test_exhausted_retries_raise_unavailable_with_generic_message` (message contains status code, contains neither the query text nor the request body), `test_timeout_is_retried`, `test_failures_are_not_cached`, `test_success_is_cached_second_call_makes_no_request`, `test_user_agent_is_generic` (`geomash/<VERSION>`), `test_concurrent_callers_each_retry_independently` (8 threads each request a distinct place id whose stub answers 503 then 200; assert every thread gets its own parsed result, each id was requested exactly twice, and no recorded sleeper delay exceeds `MAX_DELAY`).
- [ ] **Step 2:** Run `bundle exec ruby -Ilib -Itest test/getty/client_test.rb`. Expected: FAIL.
- [ ] **Step 3:** Implement. Private `request(...)` loop with local `attempt` and `started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)`; retry on codes 429/502/503/504, timeouts (`response.timed_out?`) and connection failures (`code == 0`); delay `[BASE_DELAY * 2**(attempt-1), MAX_DELAY].min * (0.5 + rand/2)`; stop when `attempt == MAX_ATTEMPTS` or the budget would be exceeded. Log only `"Getty request failed: status=<code>"` via `Geomash.logger`. Use `Typhoeus::Request.new(...).run` per call (no shared Hydra or memoized request).
- [ ] **Step 4:** Run the test. Expected: PASS.
- [ ] **Step 5: Checkpoint.**

---

### Task 5: `LinkedArtPlace` and `PlaceTypeMap`

**Files:**
- Create: `lib/geomash/getty/linked_art_place.rb`, `lib/geomash/getty/place_type_map.rb`, `test/getty/linked_art_place_test.rb`, `test/getty/place_type_map_test.rb`, fixtures `test/fixtures/getty/place_7013534.json` (trimmed copy of the real document for Cape Canaveral: keep `id`, `_label`, `classified_as`, `defined_by`, `identified_by` names, `part_of`; drop `referred_to_by`/`subject_of`) and small hand-written fixtures `place_pinyin_only.json`, `place_no_parent.json`, `place_non_preferred_type.json`

**Interfaces:**
- Produces:
  - `Geomash::Getty::LinkedArtPlace.new(document_hash)`; `#id -> String` (digits from the `http://vocab.getty.edu/tgn/<id>` identifier); `#label -> String|nil` (preferred-term Name: English, then no language, then `zh-latn-pinyin`, then first available; blank and `'-'` ignored); `#coords -> Hash|nil` `{ latitude:, longitude:, combined: }` strings parsed from `defined_by` WKT `POINT(<lon> <lat>)`, with the legacy rule that a value like `.5`/`-.5` gets a leading `0`; `#place_type_id -> String|nil` (AAT numeric id, preferred place type first, then non-preferred); `#place_type_label -> String|nil` (inline label of that type); `#parent_id -> String|nil` (`part_of` entry classified as preferred parent, else first).
  - `Geomash::Getty::PlaceTypeMap.hier_key(aat_id, label) -> Symbol|nil` (the existing AAT-id table from the old `tgn.rb`, as one frozen hash; `'300387081'` maps to `:state` when `label == 'District of Columbia'` else `:territory`); `PlaceTypeMap::WORLD_TYPE_ID = '300386699'`.

- [ ] **Step 1: Write failing tests**: for fixture 7013534: `id == '7013534'`, `label == 'Canaveral, Cape'`, `coords == { latitude: '28.45', longitude: '-80.5333', combined: '28.45,-80.5333' }`, `place_type_id == '300008850'`, `place_type_label == 'capes (landforms)'`, `parent_id == '1002200'`. Others: pinyin-only fixture returns the pinyin label; no-parent fixture `parent_id` nil; non-preferred fixture returns that type; WKT `POINT(-0.5 47.333)` gives `latitude '47.333'`, `longitude '-0.5'`; `POINT(.5 -.25)` gives `longitude '0.5'`, `latitude '-0.25'`. Map: `hier_key('300008347','x') == :city`, `'300128207' => :country`, `'300387081'` with DC label `:state`, with other label `:territory`, unknown id `nil`, and a table-driven test over every id in the old `case` statements.
- [ ] **Step 2:** Run both test files. Expected: FAIL.
- [ ] **Step 3:** Implement both classes. The AAT table is copied from the old `case` branches in `lib/geomash/tgn.rb` lines 150-178 and 366-395 (merge them; note the first list also includes `300387064` and `300000705` for `:area`).
- [ ] **Step 4:** Run both. Expected: PASS.
- [ ] **Step 5: Checkpoint.**

---

### Task 6: `Getty::Sparql` and the ancestor query

**Files:**
- Create: `lib/geomash/getty/sparql.rb`, `test/getty/sparql_test.rb`

**Interfaces:**
- Produces:
  - `Geomash::Getty::Sparql.literal(string) -> String` (a double-quoted SPARQL string literal; escapes `\`, `"`, newlines and tabs; the result is later used with `STR(...) = ` or regex helpers below).
  - `Sparql.exact_label_filter(var, text) -> String` (case-insensitive exact match: `FILTER(LCASE(STR(?var)) = <literal of text.downcase>)`; no regex, so metacharacters in `text` are literal).
  - `Sparql.ancestors_query(tgn_id) -> String` returning rows `?ancestor ?label ?type` for every `crm:P89_falls_within+` ancestor with `rdfs:label` and `P2_has_type`.
  - `Sparql::PREFIXES` (CIDOC-CRM `crm:`, `rdfs:`, `tgn:`, `aat:`).
  - `Sparql.place_search_query(label:, type_ids:, within: []) -> String` used by Task 8.
- **Discovery (Step 3, throttled):** confirm the exact CIDOC shape with at most 6 real requests, one every 5 s, from a scratch script outside the repo (credentials are not involved). Known from earlier probing: parent is `crm:P89_falls_within`, type is `crm:P2_has_type`, geometry `crm:P168_place_is_defined_by`, label `rdfs:label`, and place types sit in `P2_has_type` alongside non-place-type AAT classifications, so the query must restrict to place-type AAT concepts. Record what you learned as a comment on the builder method, not in docs.

- [ ] **Step 1: Write failing tests**: `literal('O\'Fallon') ` stays valid; `literal('a"b\\c')` yields `"a\"b\\c"`; newline becomes `\n`; `exact_label_filter(:l, 'Hồ Chí Minh')` contains the accented text verbatim and no `regex`; `ancestors_query('7013534')` contains `tgn:7013534`, `P89_falls_within+`, `PREFIX`, and rejects a non-numeric id with `ArgumentError`; query strings contain no raw user-supplied text outside `literal`.
- [ ] **Step 2:** Run `bundle exec ruby -Ilib -Itest test/getty/sparql_test.rb`. Expected: FAIL.
- [ ] **Step 3:** Run the discovery requests, then implement.
- [ ] **Step 4:** Run the test. Expected: PASS.
- [ ] **Step 5: Checkpoint.**

---

### Task 7: `AncestorResolver`, `HierarchyBuilder`, and `TGN.get_tgn_data`

**Files:**
- Create: `lib/geomash/getty/ancestor_resolver.rb`, `lib/geomash/getty/hierarchy_builder.rb`, `test/getty/ancestor_resolver_test.rb`, `test/getty/hierarchy_builder_test.rb`, cassettes under `test/cassettes/tgn/`
- Modify: `lib/geomash/tgn.rb` (`get_tgn_data` becomes a facade; delete the old body and all `blazegraph_*`, `tgn_from_context`, `aat_from_context`, `GETTY_TGN_HEADERS`), `test/tgn_test.rb`

**Interfaces:**
- Consumes: `Client.get_place`, `Client.sparql` (Task 4); `LinkedArtPlace`, `PlaceTypeMap` (Task 5); `Sparql.ancestors_query` (Task 6).
- Produces:
  - `Geomash::Getty::Ancestor = Struct.new(:id, :label, :place_type_id, keyword_init: true)`.
  - `Geomash::Getty::AncestorResolver.call(place) -> Array<Ancestor>` (`place` is a `LinkedArtPlace`; returns `[]` when `parent_id` is nil; primary: one `Client.sparql(ancestors_query)`; fallback when the SPARQL call raises `UnavailableError` or returns no rows for a place that has a parent: walk `Client.get_place(parent_id)` upward with a depth cap `MAX_DEPTH = 12`, stopping at a missing `parent_id` or a repeated id).
  - `Geomash::Getty::HierarchyBuilder.call(place, ancestors) -> Hash` with exactly `:coords`, `:hier_geo`, `:non_hier_geo` (`nil` for empty `hier_geo`/`non_hier_geo`/coords, preserving legacy rules: place's own type maps into `hier_geo` when mapped, is `non_hier_geo` `{value:, qualifier:}` when unmapped (qualifier = singularized inline type label with the legacy edge cases `caves coves reserves isthmuses rioni quartieri sestieri`, trailing parenthetical removed, `nil` when the label already contains the qualifier), `'World'` for type `300386699`; ancestors fill `hier_geo` with `||=` semantics in the order returned).
  - `Geomash::TGN.get_tgn_data(tgn_id) -> Hash|nil`: returns `nil` for blank/non-numeric ids (after `to_s.strip`) with no request, for `NotFoundError`, and for `UnavailableError` (logged); cache key namespace `'tgn/data'` caches the final hash.

- [ ] **Step 1: Write failing unit tests** with WebMock stubs and the Task 5 fixtures: resolver returns SPARQL rows as `Ancestor`s in order; resolver falls back to the `part_of` walk when SPARQL returns 503 three times (assert request counts) and when SPARQL returns zero rows; walk stops at the depth cap and on a cycle; builder: a city with county/state/country/continent ancestors produces those `hier_geo` keys; Cape Canaveral produces `non_hier_geo == { value: 'Canaveral, Cape', qualifier: nil }`; unmapped type `'300132316'`-style label `bays (bodies of water)` yields qualifier `bay`; DC special case; World. Facade: `get_tgn_data(' 7013445 ')` trims, `get_tgn_data('invalid_identifier')`, `''` and `nil` return `nil` with `assert_no_requests` (WebMock `assert_not_requested`), 404 returns `nil`.
- [ ] **Step 2:** Run `bundle exec ruby -Ilib -Itest test/getty/ancestor_resolver_test.rb test/getty/hierarchy_builder_test.rb`. Expected: FAIL.
- [ ] **Step 3:** Implement the two classes and the facade.
- [ ] **Step 4:** Rewrite `test/tgn_test.rb` to wrap each ID in `with_getty_cassette("tgn/<id>")`, keeping every existing ID and assertion (including the Harbin pinyin case, Atlanta/Montmorency, Cape Canaveral, Blue Hills `reserve`, Tiburtino `quartiere`, Morro Ayutla `cove`, `invalid_identifier` nil). Add a Piacenza case from the owner's example (`45.016667`, `9.666667`, hier keys `city province continent region country`; find its TGN id with a throttled SPARQL probe).
- [ ] **Step 5: Record cassettes**: `GEOMASH_RECORD_DELAY=5 bundle exec rake getty:record` (about two requests per id; roughly 5 minutes). Then `bundle exec ruby -Ilib -Itest test/tgn_test.rb`. For every assertion that fails because Getty's data changed, update the assertion and append a line to `docs/agents/plans/value-changes.md` (`id | field | old | new`). Failures from our own derivation (formatting, singularizing, label precedence) are fixed in code instead.
- [ ] **Step 6:** Re-run the whole TGN test set offline (`GEOMASH_VCR_RECORD` unset). Expected: PASS with zero real requests.
- [ ] **Step 7: Checkpoint.**

---

### Task 8: `IdLookup` and `TGN.tgn_id_from_geo_hash`

**Files:**
- Create: `lib/geomash/getty/id_lookup.rb`, `test/getty/id_lookup_test.rb`, cassettes under `test/cassettes/tgn_lookup/`
- Modify: `lib/geomash/tgn.rb` (replace `tgn_id_from_geo_hash` and delete `tgn_sparql_request`), `lib/geomash/getty/sparql.rb` (if Task 6's `place_search_query` needs adjusting)

**Interfaces:**
- Consumes: `Client.sparql`, `Sparql.place_search_query`, `Sparql.exact_label_filter`, `Geomash::Constants::COUNTRY_TGN_LOOKUP`, `Geomash::Standardizer.parsed_and_original_check`.
- Produces: `Geomash::Getty::IdLookup.call(geo_hash) -> Hash|nil` with `:id` (String), `:rdf` (`"https://vocab.getty.edu/tgn/<id>.rdf"` form kept unless the discovery in Task 6 shows it no longer resolves; note the outcome for the owner), `:parse_depth` (1 country, 2 state, 3 city, 4 neighborhood), `:original_string_differs`. `Geomash::TGN.tgn_id_from_geo_hash(geo_hash)` delegates and returns `nil` when `tgn_enabled?` is false, on `UnavailableError`, or when nothing matched.
- Behavior to preserve (from the old code): US state lookup restricted to places within United States (`7012149`) with type state or national district; non-US state lookup restricted to the found country with the listed place types; city lookup tries preferred label first then any label (Newton vs Newtown); city without state when the state part is blank (Tokyo, Japan); neighborhood within country/state/city, then a second try restricted to neighborhood or inhabited place without the city restriction; `'Ho Chi Minh'` rewritten to `'Hồ Chí Minh'`; `:original_string_differs` set when a deeper level finds nothing, else from `Standardizer.parsed_and_original_check`. The old 60-second sleep and the retry loop are deleted: `Client` owns retries.

- [ ] **Step 1: Write failing tests** with WebMock stubs of canned SPARQL result JSON: `test_country_only_returns_depth_1`, `test_us_state_returns_depth_2`, `test_city_returns_depth_3_and_prefers_preferred_label`, `test_city_without_state_in_country_with_no_state_breakdown`, `test_neighborhood_second_try_without_city_restriction`, `test_unmatched_state_sets_original_string_differs`, `test_ho_chi_minh_is_rewritten`, `test_label_with_quote_and_regex_characters_is_matched_literally` (e.g. city `O'Fallon`, `St. (Louis)`: assert the posted query body contains the escaped literal and the lookup still returns an id), `test_unavailable_returns_nil`, `test_disabled_returns_nil_without_request`.
- [ ] **Step 2:** Run `bundle exec ruby -Ilib -Itest test/getty/id_lookup_test.rb`. Expected: FAIL.
- [ ] **Step 3:** Implement `IdLookup` as one private method per level (`country`, `state`, `city`, `neighborhood`) each returning an id or nil.
- [ ] **Step 4:** Update `test/geomash_test.rb` TGN assertions to run inside `with_getty_cassette('tgn_lookup/<test_name>')` (parser and Geonames stubbing is Task 10, so for now only `tgn_id_from_geo_hash` calls with hand-built geo hashes are cassette-backed). Add `test/tgn_lookup_test.rb` containing one hash-in/id-out case per ID the old `geomash_test.rb` asserted (`7007517 2049596 7003321 7003692 7012149 7010587 7013445 7007567 7013962 7015002 1000145 1000120 2051159 7000299 7002448 7001069 7032056`).
- [ ] **Step 5: Record cassettes**: `GEOMASH_RECORD_DELAY=5 bundle exec rake getty:record` for the new tests only (pass the file via `TEST=test/tgn_lookup_test.rb`). Each unmatched ID goes into `docs/agents/plans/value-changes.md` under "unmatched" with the reason; do not weaken the assertion.
- [ ] **Step 6:** Delete everything left over in `tgn.rb` so it contains only the facade; confirm `grep -in "blazegraph\|skos\|vocab.getty.edu/sparql" lib` returns nothing. Run `bundle exec ruby -Ilib -Itest test/tgn_lookup_test.rb test/tgn_test.rb`. Expected: PASS offline.
- [ ] **Step 7: Checkpoint.**

---

### Task 9: Geocoder cache store and removal of `AutoexpireCache*`

**Files:**
- Create: `lib/geomash/geocoder_cache_store.rb`, `test/geocoder_cache_store_test.rb`
- Delete: `lib/geomash/autoexpire_cache_dalli.rb`, `lib/geomash/autoexpire_cache_redis.rb`
- Modify: `lib/geomash.rb` (requires), `lib/geomash/parser.rb` (cache enablement), `README.md`

**Interfaces:**
- Consumes: `Geomash::Cache` (Task 3); `Geocoder::CacheStore::Base` (geocoder 1.8: `read(url)`, `write(url, value)`, `remove(key)`, `keys`).
- Produces: `Geomash::GeocoderCacheStore < ::Geocoder::CacheStore::Base` with `.new(ttl: Integer = Geomash::Cache.default_ttl)`; `#read(url)`, `#write(url, value)`, `#remove(url)` operate on `Geomash::Cache.key('geocoder', url)` so the URL (which carries API keys) is never a key; `#keys` returns `[]` (so `expire(:all)` is unsupported and documented). No configure helper is added: host apps call `::Geocoder.configure(cache: Geomash::GeocoderCacheStore.new)`; `Parser` keeps calling `Geocoder::Lookup.get(<name>).cache.expire(url)` only when `parser_cache_enabled` is true.

- [ ] **Step 1: Write failing tests**: `test_write_then_read_round_trips`, `test_keys_never_contain_the_url_or_api_key` (write with a URL containing `key=test-key`, then assert no key in the underlying `MemoryStore` includes `test-key`), `test_remove_expires_entry`, `test_expire_single_url_through_geocoder_cache` (build `::Geocoder::Cache.new(store, {})`, write, `expire(url)`, read is nil), `test_null_store_means_no_caching`, `test_autoexpire_classes_are_gone` (`refute defined?(Geomash::AutoexpireCacheDalli)`).
- [ ] **Step 2:** Run `bundle exec ruby -Ilib -Itest test/geocoder_cache_store_test.rb`. Expected: FAIL.
- [ ] **Step 3:** Implement the store; delete the two files and their requires; replace the README cache section with `::Geocoder.configure(cache: Geomash::GeocoderCacheStore.new)` and a migration note (old classes removed; `blazegraph:` config keys are ignored).
- [ ] **Step 4:** Run the test. Expected: PASS. Run `grep -rn "Autoexpire" lib test README.md` (only the migration note and the "gone" test may match).
- [ ] **Step 5: Checkpoint.**

---

### Task 10: Stub geocoders and Geonames; make the whole suite offline

**Files:**
- Modify: `test/parser_test.rb`, `test/geonames_test.rb`, `test/geomash_test.rb`, `test/standardizer_test.rb` (only if it makes requests)
- Create: `test/fixtures/geocoder/*.json` (hand-written canned Mapquest/Bing/Google responses), `test/fixtures/geonames/*.xml`, `test/fixtures/parser_results.yml`, helper additions in `test/support/helpers.rb`

**Interfaces:**
- Produces: `stub_parser_results(term => normalized_hash)` helper (swaps `Geomash::Parser.parse_mapquest_api`, `parse_bing_api`, `parse_google_api` with `swap_singleton`); `stub_geonames(...)` helper registering WebMock stubs for `api.geonames.org/search` and `/hierarchy`.

- [ ] **Step 1:** Per the spec section 9: `parser_test.rb` runs the real `Parser` against canned HTTP JSON (WebMock) for a few representative addresses and keeps its assertions. `geomash_test.rb` stubs the three Parser entry points with normalized hashes from `parser_results.yml`, runs TGN from cassettes (Task 8) and Geonames from canned XML, and keeps assertions about the TGN and Geonames attachment, `original_string_differs` and pipeline fallback order (mapquest blank, then bing, then google). Assertions that only recorded a live geocoder's opinion are rewritten against the canned response and listed in `value-changes.md`.
- [ ] **Step 2:** Run `bundle exec ruby -Ilib -Itest test/geomash_test.rb`. Expected: FAIL before fixtures exist; implement fixtures and helpers.
- [ ] **Step 3:** `geonames_test.rb` no longer skips: with config `geonames_username: test-user` it asserts `get_geonames_data('4984500')` against the canned hierarchy XML (same assertions as today).
- [ ] **Step 4:** Run `bundle exec rake test` with the network disabled by WebMock. Expected: all tests PASS and no `WebMock::NetConnectNotAllowedError`.
- [ ] **Step 5: Checkpoint.**

---

### Task 11: Rails matrix and no-Rails load

**Files:**
- Modify: `Appraisals` (add a trailing newline; keep names `rails-7.2`, `rails-8-stable`, `rails-8-1-stable`), `test/test_helper.rb` (only if Rails 8.x needs it), any lib file that fails on a version
- Create: `test/no_rails_load_test.rb` (runs `ruby -Ilib -e "require 'geomash'; abort unless Geomash::Cache.store.is_a?(ActiveSupport::Cache::MemoryStore)"` in a subprocess with `Rails` undefined)

- [ ] **Step 1:** Write the no-Rails test; run `bundle exec ruby -Ilib -Itest test/no_rails_load_test.rb`. Expected: PASS (or FAIL, which shows what to fix).
- [ ] **Step 2:** `bundle exec appraisal install`, then run the suite on each gemfile: `BUNDLE_GEMFILE=gemfiles/rails_7.2.gemfile bundle exec rake test`; `BUNDLE_GEMFILE=gemfiles/rails_8_stable.gemfile bundle exec rake test`; `BUNDLE_GEMFILE=gemfiles/rails_8_1_stable.gemfile bundle exec rake test`. Expected: PASS on 7.2.4 and 8.0.5.x; if 8.1 fails, fix it unless the cause is outside this repo, and report it.
- [ ] **Step 3:** Confirm resolved versions: `BUNDLE_GEMFILE=<each> bundle exec ruby -e 'require "rails"; puts Rails::VERSION::STRING'` prints 7.2.4.x / 8.0.5.x / 8.1.x.
- [ ] **Step 4: Checkpoint.**

---

### Task 12: RuboCop

**Files:**
- Modify: `geomash.gemspec` (dev deps `rubocop`, `rubocop-performance`, `rubocop-minitest`, `rubocop-rake`), `Gemfile` (remove the duplicate rubocop lines), `CLAUDE.md` (Commands section)
- Create: `.rubocop.yml`, `.rubocop_todo.yml`

- [ ] **Step 1:** The owner already installed `rubocop` (`~> 1.93`) and `rubocop-performance` in the `Gemfile` but has not configured them: move them into the gemspec development dependencies (keeping those version constraints), add `rubocop-minitest` and `rubocop-rake`, `bundle install`. `.rubocop.yml`: `plugins: [rubocop-performance, rubocop-minitest, rubocop-rake]`, `AllCops: TargetRubyVersion: 3.3, NewCops: enable, Exclude: [gemfiles/**, test/internal/**, vendor/**]`, `inherit_from: .rubocop_todo.yml`.
- [ ] **Step 2:** Run `bundle exec rubocop -A` limited to the new files in `lib/geomash/getty/`, `lib/geomash/cache.rb`, `lib/geomash/geocoder_cache_store.rb`, `lib/geomash/tgn.rb` and the new tests; remaining new-code offenses are fixed by hand (no per-file disables in new code).
- [ ] **Step 3:** Generate the todo for legacy files only: `bundle exec rubocop --auto-gen-config --no-auto-gen-timestamp`; review that the todo mentions no new files.
- [ ] **Step 4:** Run `bundle exec rubocop`. Expected: `no offenses detected`. Run `bundle exec rake test` again to confirm autocorrect broke nothing.
- [ ] **Step 5:** Update `CLAUDE.md` Commands with `bundle exec rubocop`, `bundle exec rubocop -a`, the appraisal commands, and the offline-test/recording workflow; remove the "mid-change" and Blazegraph legacy notes.
- [ ] **Step 6: Checkpoint.**

---

### Task 13: GitHub Actions, docs and version

**Files:**
- Create: `.github/workflows/ci.yml`
- Modify: `README.md`, `CONTRIBUTING.md`, `config/geomash.yml.sample`, `lib/geomash/version.rb` (`0.6.0`), `Rakefile` (`default` runs tests; rdoc task fixed or removed)

- [ ] **Step 1:** `ci.yml`: `permissions: contents: read`; trigger on `pull_request` and `push` to `main`; job `test` with matrix `ruby: ['3.3', '3.4']` × `gemfile: [rails_7.2, rails_8_stable, rails_8_1_stable]`, `BUNDLE_GEMFILE: gemfiles/${{ matrix.gemfile }}.gemfile`, `ruby/setup-ruby` with `bundler-cache: true`, run `bundle exec rake test`; the `rails_8_1_stable` entries use `continue-on-error: true`; job `rubocop` runs `bundle exec rubocop`. Pin every third-party action to a full commit SHA with the tag in a comment. No secrets, no `GEOMASH_VCR_RECORD`.
- [ ] **Step 2:** Validate the YAML: `ruby -ryaml -e 'YAML.load_file(".github/workflows/ci.yml")'` (no error) and, if `actionlint` is installed, run it.
- [ ] **Step 3:** README: remove all Blazegraph text; document Getty endpoints, caching (`Rails.cache`, `cache_*` config, `Geomash.cache_store=`, `Geomash::GeocoderCacheStore`), `tgn_enabled`, the migration note, and the test/recording workflow. Strip Blazegraph from `config/geomash.yml.sample` (all three environments) and add the cache keys. Bump the version.
- [ ] **Step 4:** Final verification (run, do not assume): `grep -rin "blazegraph\|skos\|AutoexpireCache" --include=* . | grep -v "^./docs\|^./.git/"` returns only the migration note; `bundle exec rubocop`; the three appraisal test runs from Task 11; `git status --short` shows no `.claude/`, `superpowers/` or secret files.
- [ ] **Step 5: Checkpoint:** report to the owner: files changed, `value-changes.md` entries (for review), unmatched ID-lookup cases, the legacy `nil`-on-outage behavior of `get_tgn_data`, and that nothing is committed.
