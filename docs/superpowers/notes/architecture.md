# Architecture notes

Component-level detail behind the short map in `CLAUDE.md`. All code lives under `lib/geomash/` and is wired together
by `lib/geomash.rb`. Everything is class/module methods (no instances to manage), and everything that talks to Getty
is stateless and thread-safe.

## `Geomash.parse(term, parse_term = false)`

1. `Parser` (provider code in `parser/`) geocodes the string, falling through on blank results:
   `parse_mapquest_api` (deprecated: warns once per process via `Geomash.deprecator` when a Mapquest key is configured
   and a request is made; behaviour unchanged) -> `parse_bing_api` -> `parse_google_api`. Each returns a normalized
   hash (`:city_part`, `:state_part`, `:country_part`, `:street_part`, coordinates, etc.). `parse_term = true` first runs
   `Standardizer.parse_for_geographic_term` to extract the geographic piece of an LCSH-style subject (USA only).
2. If a country was found, `TGN.tgn_id_from_geo_hash` looks up a TGN ID. If that misses, or the match differs from the
   original string and a state is present, it retries with `Standardizer.try_with_entered_names` (using the originally
   entered names rather than the geocoder's) and keeps whichever result has the greater `:parse_depth`.
3. `Geonames.geonames_id_from_geo_hash` adds a `:geonames` match.

## TGN and the `Geomash::Getty` namespace

`tgn.rb` is a thin facade over `lib/geomash/getty.rb` and `lib/geomash/getty/`. TGN is Getty-only: the Linked Art place
documents and the SPARQL endpoint, both at `data.getty.edu`. There is no alternative or local backend, and no SKOS
parsing.

- `TGN.get_tgn_data(id)` returns `:coords`, `:hier_geo`, `:non_hier_geo` for a TGN ID (nil when disabled, unknown, or
  Getty is unreachable; partial data is never returned or cached). `TGN.tgn_id_from_geo_hash` finds an ID. Getty
  failures are rescued here and logged generically.
- `Getty::BASE_URL`, `SPARQL_URL` and `TGN_URL` (in `getty.rb`) are the only places Getty hosts and paths are spelled
  out; build URLs from them. A place is at `"#{TGN_URL}/<id>"`.
- `Getty::Client`: the only code that touches the network (Typhoeus). `get_place(id)` fetches a Linked Art place
  document, `sparql(query)` runs a SPARQL query. Bounded retries with backoff, local retry state, errors are
  `Getty::NotFoundError` / `Getty::UnavailableError`; successful responses are cached through `Geomash::Cache`, errors
  never are.
- `Getty::Sparql`: pure builders for the SPARQL query strings (every non-id value goes through one escaping routine).
  What the live data looks like is in `getty-sparql-data.md` in this folder.
- `Getty::LinkedArtPlace`: offline reader for one Linked Art place document (label, coordinates, place type, preferred
  parent, ...); never raises on odd shapes.
- `Getty::Vocab`: the one home of Getty identifiers (AAT/TGN ids, URI patterns, place-type id lists) and the AAT
  place-type id -> `hier_geo` key table (`Vocab.hier_key`; national districts depend on the place label).
- `Getty::AncestorResolver`: finds a place's ancestors along the preferred-parent chain (one SPARQL request, falling
  back to walking `part_of` documents).
- `Getty::HierarchyBuilder`: turns a place plus its ancestors into the `get_tgn_data` hash.
- `Getty::IdLookup`: country -> state -> city -> neighborhood label search used by `tgn_id_from_geo_hash`.

## Other components

- `Geomash::Cache` (`cache.rb`): thin wrapper over any `ActiveSupport::Cache::Store` resolved with
  `ActiveSupport::Cache.lookup_store` (`Rails.cache` when Rails is loaded, otherwise a bounded in-process memory store;
  `Geomash.cache_store=` or the `cache_store` config name overrides), plus a small private single-flight guard. Keys
  are `geomash/v1/<namespace>/<sha256>`, only non-nil successes are stored (empty results get a shorter TTL), and
  concurrent fetches of one key in a process are coalesced. This is what caches Getty responses.
- `Geomash::Geonames` (`geonames.rb`): plain-`http://` client for api.geonames.org (the https certificate does not
  verify; TLS verification is never turned off). Request/connect timeouts, retries on 500/timeouts, and successful
  answers are cached through `Geomash::Cache` (error-status answers never; the username is not in the key).
- `Geomash::GeocoderCacheStore` (`geocoder_cache_store.rb`): a Geocoder cache store backed by `Geomash::Cache`, passed
  to `::Geocoder.configure(cache: ...)` by the host app and only used when `parser_cache_enabled` is true. Keys are
  digests of the request URL (which carries API keys); `expire(:all)` is not supported.
- `Geomash::Text` (`text.rb`): `Text.ascii` folds accents and typographic punctuation to ASCII for comparisons
  (replaces stringex; non-Latin text is left unchanged, never turned into `?`).
- `Standardizer` (helpers in `standardizer/`): string cleanup, LCSH parsing, `dedup_geo` list deduplication, and
  `parsed_and_original_check` (sets `:original_string_differs`, which signals whether a TGN/Geonames entry can fully
  replace the original string).
- `Constants` (a module of frozen tables): `STATE_ABBR`, `JUNK_TERMS`, `COUNTRY_TGN_LOOKUP`, and `STATE_TOWN_TGN_IDS`
  (hardcoded TGN IDs used by `TownLookup` to skip web calls; currently Massachusetts towns).

## Configuration

Config is read from `<app_root>/config/geomash.yml`, keyed by environment (`Geomash.config` in `lib/geomash.rb`).
Outside Rails, `app_root` is `.` and the environment is `development`, so from a checkout the file is
`config/geomash.yml` (gitignored; copy from `config/geomash.yml.sample`). The test suite uses
`test/internal/config/geomash.yml` (placeholder values only).

- TGN lookups are enabled unless the config sets `tgn_enabled: false` (`Geomash::TGN.tgn_enabled?`).
- Caching options (`cache_enabled`, `cache_ttl`, `cache_empty_ttl`, `cache_store`) are documented in the sample config
  and in `lib/geomash/cache.rb`. `cache_store` takes a store name (`memory`, `null_store`, `redis_cache_store`,
  `mem_cache_store`; an unknown name raises). Anything with options (and any `file_store` path) is set in Ruby with
  `Geomash.cache_store = [:redis_cache_store, { url: ... }]` (any `ActiveSupport::Cache.lookup_store` argument).
