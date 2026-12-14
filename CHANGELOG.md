# Changelog

All notable changes to Geomash are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/). Add new entries under "Unreleased" as part of the change that
makes them, and move them under a version heading when releasing.

## [Unreleased]

### Changed

- `Geomash::Cache` is simplified (a per-key lock instead of its own scheduler) with no API change, and the test app now redacts credentials from its log.

## [0.6.0]

0.6.0 is a breaking release; "Upgrading to 0.6.0" in the README has the details and reasons.

### Added
- Ruby 3.4 support: it is the recommended and default version and the gem loads without warnings on it. Ruby 3.3 stays
  supported until its end of life in March 2027 (`required_ruby_version >= 3.3`). Ruby 4.0 support is in development
  (CI runs it without blocking).
- `Geomash::Text.ascii`, which folds accents and typographic punctuation to ASCII for comparisons.
- `Geomash::Getty` (Linked Art place documents and SPARQL at `data.getty.edu`) behind the unchanged `Geomash::TGN`
  facade, with bounded retries, negative caching of unknown places, and one followed redirect to another TGN id.
- `Geomash::Cache`, a thin layer over any `ActiveSupport::Cache::Store` (`Rails.cache` when Rails is loaded, a bounded
  in-process memory store otherwise) with a small in-process guard so concurrent callers share one fetch.
  Configure it with `cache_enabled`, `cache_ttl`, `cache_empty_ttl` and `cache_store` in `geomash.yml`, or
  `Geomash.cache_store =` with any `ActiveSupport::Cache.lookup_store` argument.
- Geonames answers are cached, and Geonames requests have connect and total timeouts.
- `Geomash.deprecator`; Mapquest support is deprecated (one warning per process when a Mapquest request is made).
- Snake_case aliases `Standardizer.lcshize` and `Standardizer.utf8_encode`.
- Recorded VCR cassettes for Getty and Geonames (`rake getty:record`, `rake geonames:record`), RuboCop, GitHub Actions
  CI for Ruby 3.3, 3.4 and 4.0 (4.0 non-blocking) on Rails 7.2, 8.0 and 8.1, and Appraisal gemfiles.

### Changed
- Getty identifiers live in one place, `Geomash::Getty::Vocab`.
- `TGN.get_tgn_data`'s `non_hier_geo` qualifier is kept for places such as "Smoke Hole Caverns" (`cave`) and
  "Suez, Isthmus of" (`isthmus`); it is dropped only when the first or last word of the place name is the place type.
- `TownLookup.state_town_lookup` returns the longest matching town name and is nil-safe
  (`('MA', 'Wareham')` now returns Wareham's id, not Ware's).
- `Geomash::Constants` is a module of frozen tables; `Parser`, `Standardizer`, `Geonames`, `TownLookup` and
  `lib/geomash.rb` were rewritten in current Ruby style with their public API unchanged.
- An unknown `cache_store` name in `geomash.yml` raises an `ArgumentError`; use `Geomash.cache_store=` for stores that
  need options (there is no `file_store` config name).
- `TGN` results come from Getty's current data (some labels, parents and coordinates differ from 0.5.x);
  `:rdf` is now `https://data.getty.edu/vocab/tgn/<id>`; `tgn_enabled: false` really disables TGN lookups; TGN
  functions return `nil` when Getty is unreachable.

### Deprecated
- Mapquest support (a decision on removal is pending).

### Removed
- The `stringex` dependency (replaced by `Geomash::Text`).
- `Geomash::AutoexpireCacheDalli`, `Geomash::AutoexpireCacheRedis` (use `Geomash::GeocoderCacheStore`) and Blazegraph
  support.

### Fixed
- `Standardizer` no longer uses `Fixnum` (a `NameError` on Ruby 3.2+) or ActionView.
- Getty redirects and other 3xx answers are handled in code rather than followed blindly.

[Unreleased]: https://github.com/samvera-labs/geomash/compare/v0.6.0...HEAD
[0.6.0]: https://github.com/samvera-labs/geomash/releases/tag/v0.6.0
