# Geomash release: Getty Linked Art refactor, Rails.cache, RuboCop, CI

Date: 2026-12-08 · Status: draft for approval · Branch: `getty-linkedart-update`

## 1. Intent

Getty replaced its SKOS-based vocabulary service with a Linked Art / CIDOC-CRM
service. `Geomash::TGN` still parses SKOS-shaped responses and calls endpoints
that no longer exist or no longer answer, so every TGN lookup is broken. This
release makes TGN work again against the new service, and uses the opportunity
to pay down the structural debt that made the old code hard to change: one
684-line file, Blazegraph branches everywhere, no linter, caching that is
bolted onto the HTTP client, and tests that cannot run without credentials.

Callers of `Geomash.parse`, `TGN.get_tgn_data` and `TGN.tgn_id_from_geo_hash`
must see **no change in the shape of what they get back**.

## 2. Goals

1. `Geomash::TGN` rewritten against Getty's Linked Art data and SPARQL service.
   Output of `get_tgn_data` identical to today (`:coords`, `:hier_geo`,
   `:non_hier_geo`, values and key names as asserted in `test/tgn_test.rb`).
2. All Blazegraph code, config and docs removed (code, `README.md`,
   `config/geomash.yml.sample`, `CLAUDE.md`).
3. Caching rebuilt on `Rails.cache` (task 5 of the release goals, now in scope).
   `AutoexpireCacheDalli` / `AutoexpireCacheRedis` deleted. Large SPARQL
   responses and place documents are cached; the Geocoder cache is rebuilt on
   the same layer.
4. RuboCop (+ plugins) installed, configured and passing in CI.
5. Works on Rails/ActiveSupport 7.2, 8.0 and 8.1 via Appraisal + Combustion.
   Rails stays optional (the gem still loads without it).
6. GitHub Actions workflow running the Rails matrix and RuboCop.
7. Deterministic test suite: Getty traffic replayed from VCR cassettes, every
   other external service stubbed.

## 3. Non-goals / anti-goals

- No change to `Geomash.parse`'s pipeline order or to the parsing/geocoding
  logic in `Parser`, `Standardizer` and `Geonames`, beyond what caching and
  testability require (e.g. swapping the Geocoder cache store).
- No live-credential testing, ever. No real key, username or token in tests,
  cassettes, fixtures, logs, docs or CI secrets.
- Do not mirror Getty's data locally, and do not add a persistent store beyond
  `Rails.cache`.
- Anti-goal: a rewrite that is readable but changes any value in the returned
  hashes, or that fires many more requests than today and invites throttling.
- No commits, pushes or PRs by the assistant (project rule). Changes are left
  in the working tree.

## 4. Constraints

- Ruby >= 3.3. Rails/ActiveSupport 7.2 through 8.1, optional.
- **Required to pass for release:** Rails 7.2.4 and 8.0.5.x. Rails 8.1 is a
  supported target and runs in CI, but is non-blocking.
- Getty endpoints (SKOS is not used anywhere, so no SKOS predicates, prefixes
  or `Accept-Profile` headers):
  - Place documents: `GET https://data.getty.edu/vocab/tgn/<id>`, JSON-LD
    (Linked Art, context `https://linked.art/ns/v1/linked-art.json`). No
    redirect handling needed.
  - SPARQL: `POST https://data.getty.edu/vocab/sparql` only (the old `GET
    sparql.json` form is gone). Results as `application/sparql-results+json`.
  - SPARQL data is CIDOC-CRM shaped (`P89_falls_within` for parent,
    `P2_has_type` for place type, `P168_place_is_defined_by` for geometry,
    `rdfs:label` for labels).
- The place document gives only the immediate parent (`part_of`), not the
  full ancestor list.
- Threads: the host app may be Puma with threads. No mutable class-level
  state in the new code; retries must be thread-safe (see 6.2).
- Be gentle with Getty: few requests, caching, bounded retries. Unknown whether
  rate-limit trips exist. A transient 503 was observed once on a place
  document and cleared on retry.
- Credentials (Geocoder keys, Geonames username) never appear in logs,
  exception messages, logged URLs, cache keys, cassettes or returned hashes.
- `.gitignore` already excludes `/.claude/`, `/.superpowers/` and
  `/superpowers/`. `docs/agents/` may be committed and must stay free of
  credentials.

## 5. Approaches considered

| | A. GET + one SPARQL POST per place | B. Linked Art GETs only | C. One SPARQL query for everything |
|---|---|---|---|
| Requests (cold, city) | 2 | ~6 (one per ancestor) | 1 |
| Uses documented Linked Art model | yes for the place itself | fully | no (CIDOC rows) |
| Cache sharing | per place + per query | best (ancestors shared) | per query |
| Cassette count | low | high | lowest |
| Readability | good | simplest parsing | worst |

**Decision (user): A is primary; B is the fallback.** C was rejected for
readability and because it abandons the Linked Art model the release is
targeting.

- Primary path (A): fetch the place document; fetch all ancestors (label and
  place type each) with one SPARQL POST using `crm:P89_falls_within+`.
- Fallback path (B): if the ancestor SPARQL call fails after retries or
  returns nothing for a place that has a `part_of`, walk `part_of` upward with
  GETs, each cached per place, bounded depth (a hard cap such as 12 levels so
  a malformed chain cannot loop), place type read from each ancestor's own
  document.
- Exact CIDOC predicates for the ancestor query and for ID lookup are to be
  established by the builder against Getty with a few throttled requests, then
  frozen into cassettes.

## 6. Design

### 6.1 Structure (collaborating classes under `lib/geomash/`)

`TGN` keeps its public class-method API (`tgn_enabled`, `get_tgn_data`,
`tgn_id_from_geo_hash`) and becomes a thin facade over:

- `Getty::Client`: the only code that touches the network. `get_place(id)`
  (GET JSON-LD) and `sparql(query)` (POST). Timeouts, bounded retries,
  JSON parsing, caching, error classification. One instance per call or a
  stateless module; never holds a mutable shared connection state.
- `Getty::Sparql`: prefixes, a single escaping helper that every interpolated
  value passes through, and small query builders (ancestors, country, state,
  city, neighborhood).
- `Getty::LinkedArtPlace`: wraps a place document. Preferred label (English,
  then unlabelled, then pinyin, then first available: existing precedence),
  coordinates from the WKT point (note WKT order is longitude then latitude),
  preferred place type (falling back to non-preferred), the inline place-type
  label, immediate parent id.
- `Getty::PlaceTypeMap`: the AAT-id → `hier_geo` key table currently spread
  over three duplicated `case` statements, as one frozen table plus the
  District of Columbia special case.
- `Getty::HierarchyBuilder`: turns a place plus its ancestors into
  `{coords, hier_geo, non_hier_geo}`, including the singularizing and
  qualifier rules for non-hierarchical places.
- `Getty::IdLookup`: the country → state → city → neighborhood search that
  backs `tgn_id_from_geo_hash`, keeping `:id`, `:rdf`, `:parse_depth`,
  `:original_string_differs` in the result.

Existing consumers (`Geomash.parse`, `TownLookup`, `Constants`) are unchanged.
The AAT place-type label that used to need a separate request per place is
read from the place document's inline `classified_as` labels, removing those
extra calls.

### 6.2 Thread-safe retries

- Retry state (attempt counter, delay) is a local variable of each call;
  nothing is stored on the class or on a shared object.
- Retry only idempotent calls, on 429, 502, 503, 504, timeouts and connection
  errors. A small fixed number of attempts, exponential backoff with jitter,
  honoring `Retry-After` when present, and a total time budget per call.
  Replaces the current `sleep(60)` × 3 loop.
- A cache miss for a hot key may be requested by several threads at once.
  Use `Rails.cache.fetch` with `race_condition_ttl` (and the equivalent for the
  fallback store) so one thread repopulates while others briefly reuse stale
  data, instead of all of them hitting Getty.
- Config is read once into frozen values; any lazy memoization is idempotent
  or guarded by a `Mutex`.

### 6.3 Caching (task 5, woven in)

- `Geomash::Cache`: wrapper exposing `fetch(namespace, parts, ttl:)`. Store is
  `Rails.cache` when Rails is loaded and a cache is configured, otherwise an
  in-process `ActiveSupport::Cache::MemoryStore` (bounded size). Works on
  ActiveSupport 7.2 through 8.1 without Rails.
- Keys: `geomash/<schema version>/<namespace>/<SHA-256 of canonical inputs>`.
  Inputs are the endpoint plus place id or query text. Never URLs that could
  carry credentials, never raw keys.
- What is cached: place documents, SPARQL results (compressed, since they can be
  large), and parsed `get_tgn_data` results. Only successful responses are
  cached. A successful empty SPARQL result ("no match") is cached with a
  shorter TTL. Errors and exhausted retries are never cached.
- TTLs and an on/off switch are configurable in `geomash.yml`; defaults chosen
  by the builder (place data changes rarely).
- Geocoder: replace the `AutoexpireCache*` classes with a small store adapter
  exposing the interface Geocoder expects, backed by `Geomash::Cache`, with
  hashed keys so geocoder URLs (which carry API keys) are never used as keys.
  The existing "expire this URL when the result is blank" behavior in `Parser`
  keeps working through the adapter. `parser_cache_enabled` remains the switch.
- Removal of `AutoexpireCacheDalli` / `AutoexpireCacheRedis` is a breaking
  change for host apps that reference them; the README gets a migration note
  and the version bump reflects it.

### 6.4 Blazegraph removal

Delete `tgn_from_context`, `aat_from_context`, all `blazegraph_*` branches in
`tgn.rb`, the `blazegraph:` block in `config/geomash.yml.sample`, the README
section and the corresponding notes in `CLAUDE.md`.

### 6.5 Tests

- Add `webmock` and `vcr` as development dependencies. Cassettes for Getty
  are recorded once (placed under `test/cassettes/`), matched on method, URI
  and request body. CI and default local runs use `record: :none`: no real
  Getty traffic and no unrecorded request can slip through.
- Re-recording is a deliberate, manual, throttled step (documented in the
  README/CONTRIBUTING), one request at a time with pauses.
- `test/tgn_test.rb` keeps every existing assertion (all the IDs, including
  the weird-label, non-hierarchical and invalid-ID cases) and runs against
  cassettes. Add unit tests per collaborating class, retry behavior
  (including concurrent callers), and cache behavior.
- All non-Getty services (Mapquest, Bing, Google via Geocoder, Geonames) are
  stubbed with canned responses. No credentials anywhere in tests; a committed
  test config with placeholder values replaces the git-ignored
  `config/geomash.yml` for the suite.
- Combustion boots a minimal Rails app so the suite also exercises
  `Rails.cache`; a no-Rails load test confirms the gem still loads without
  Rails.

### 6.6 Rails matrix and CI

- Appraisals: `rails-7.2` (`~> 7.2.4`), `rails-8-stable` (`~> 8.0.5`),
  `rails-8-1-stable` (`~> 8.1`), already scaffolded in `Appraisals` and
  `gemfiles/`.
- `.github/workflows/ci.yml`: matrix of Ruby (3.3 at minimum; add 3.4 if it
  stays cheap) × the three Appraisal gemfiles, `bundle exec rake` on each,
  using `ruby/setup-ruby` with bundler caching. A separate RuboCop job.
  Rails 7.2 and 8.0 jobs are required checks; the 8.1 job is non-blocking
  (`continue-on-error`). Third-party actions pinned to commit SHAs, minimal
  `permissions: contents: read`, no secrets.
- Optional, off by default: a manually triggered or scheduled live-smoke job is
  out of scope for this release.

### 6.7 RuboCop

- Add `rubocop` and plugins (`rubocop-performance`, `rubocop-minitest`,
  `rubocop-rake`) to the gemspec development dependencies (currently they are
  only in the `Gemfile`), commit `.rubocop.yml` (target Ruby 3.3, NewCops
  enabled).
- New and rewritten code must be clean. Untouched legacy files get a generated
  `.rubocop_todo.yml` so CI passes without a drive-by rewrite of
  `parser.rb` and others.
- Done last, so autocorrect does not bury the TGN rewrite diff. Update the
  Commands section of `CLAUDE.md` with the exact RuboCop commands.

## 7. Delivery order

1. Cassette/WebMock/VCR harness and stubbed test config (so the rest is
   verifiable offline).
2. TGN rewrite with Blazegraph removal and the caching layer.
3. Geocoder cache adapter; delete `AutoexpireCache*`; migrate `Parser`.
4. Rails matrix green on 7.2.4 and 8.0.5.x (8.1 checked).
5. RuboCop install and cleanup.
6. GitHub Actions workflow, README/CONTRIBUTING/`CLAUDE.md`/sample config
   updates, version bump.

## 8. Left to the builder

- Exact CIDOC SPARQL for ancestors and for each ID-lookup step, and whether
  `:rdf` in the ID-lookup result needs a new URL form.
- File and class naming details, TTL defaults, retry counts and delays,
  MemoryStore size.
- Which Ruby versions beyond 3.3 go in the CI matrix.
- Which pre-existing RuboCop offenses to fix versus park in the todo file.

## 9. Decisions and calls

**Decided by the owner: what "unchanged output" means.**
The existing assertions in `test/tgn_test.rb` and `test/geomash_test.rb` were
written against the old SKOS data, and Getty's current data may differ.

- Hash keys and shape do not change: the top-level keys `:coords`
  (`:latitude`, `:longitude`, `:combined`, all strings), `:hier_geo` and
  `:non_hier_geo` (`:value`, `:qualifier`), and `nil` where `nil` is returned
  today.
- **Values may change** to reflect Getty's current data (coordinates, labels,
  parents). Assertions are updated to match, and every such change is listed
  in the hand-off for the owner to review. No assertion is silently dropped or
  loosened.
- **The only keys allowed to vary are inside `:hier_geo`**, because they depend
  on which place types occur in a place's ancestry (for example a Piacenza
  lookup yields `city`, `province`, `region`, `country`, `continent`, and a
  US city yields `city`, `county`, `state`, `country`, `continent`). Key names
  still come from the existing set (`city`, `city_section`, `continent`,
  `country`, `province`, `region`, `state`, `territory`, `county`, `island`,
  `area`); a new key name is not introduced.
- Where a value differs only because of how Geomash derives it (coordinate
  string formatting such as a leading zero, singularizing, label-language
  precedence), the code keeps the old derivation rules.
- For `tgn_id_from_geo_hash` / `Geomash.parse`, the target is the same TGN IDs
  the tests expect today. A case that cannot be matched on the new data is
  reported with the reason, not worked around or removed.
- The VCR cassettes, once recorded and reviewed, become the source of truth
  for the Getty side of these tests.

**Decided by the owner: `tgn_enabled`.**
`TGN.tgn_enabled` is `Geomash.config[:tgn_enabled] || true`, which is always
true, so the `tgn_enabled == true` / `!= true` checks in `lib/geomash/tgn.rb`
and the ~40 `if Geomash::TGN.tgn_enabled == true` modifiers in
`test/geomash_test.rb` and `test/tgn_test.rb` never do anything. Replace them:

- Add `TGN.tgn_enabled?`: true unless the config sets `tgn_enabled` to
  `false` (key absent means enabled). This makes the documented
  `tgn_enabled: <true or false>` setting actually work, as the commit that
  introduced it intended. Library code calls `tgn_enabled?` instead of
  comparing to `true`.
- Keep `TGN.tgn_enabled` as an alias to the same boolean so host apps that call
  it do not break.
- Tests: the committed test config pins TGN on, so the redundant modifiers are
  removed instead of rewritten. One dedicated test covers the disabled path
  (`get_tgn_data` and `tgn_id_from_geo_hash` return `nil` without any request).
- README and `config/geomash.yml.sample` keep `tgn_enabled`, with a note that
  `false` now really disables TGN lookups.

**Calls made by the design author (change any of these):**

- Parser/Geonames/`Geomash.parse` tests: the geocoder and Geonames layers are
  stubbed at the result level with hand-written canned responses, one per
  address. Assertions about Geomash's own logic (parsing, standardizing,
  pipeline order, TGN/Geonames attachment) are kept; assertions that only
  record a live geocoder's opinion are rewritten against the canned response
  and listed in the hand-off.
- Cache store selection: respect the host app. If Rails is loaded, use
  `Rails.cache` as configured, including `NullStore` (a deliberate "no
  caching" choice). Only when Rails is absent use the in-process
  `MemoryStore`. A `cache_store` option in `geomash.yml` can override.
  In-flight retry protection does not depend on the cache. Cache tests use an
  explicit `MemoryStore`.
- Version: bump to `0.6.0` (breaking: removed classes, raised Ruby and
  ActiveSupport floors). Existing config files that still have a `blazegraph:`
  key are ignored without error, and the README migration note says so.
