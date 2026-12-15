# Geomash: Ruby 3.4 baseline, legacy refactor, pluggable cache

Date: 2026-12-09 · Status: approved by owner in conversation · Branch: `getty-linkedart-update`
Follows: `2026-12-08-tgn-linked-art-refactor-design.md` (still binding: output contract, credentials rule, Rails optional, offline tests).

## 1. Intent

Version 0.6.0 is not released yet. Before release, make the gem run warning-free on Ruby 3.4.13 (the owner's default) while still supporting Ruby 3.3. Bring the legacy modules (`Constants`, `Geonames`, `Standardizer`, `TownLookup`) up to current Ruby style. Make the Getty layer smaller and easier to read. Make the cache a thin layer over ActiveSupport cache stores.

## 2. Decisions (owner)

1. **Ruby:** `required_ruby_version >= 3.3` stays. RuboCop `TargetRubyVersion: 3.4`. Code must still run on 3.3, so any cop that rewrites to 3.4-only syntax (for example `it` block parameters) is disabled. CI keeps 3.3 and 3.4.
2. **Ruby 3.4 out of the box:** loading the gem with `ruby -W` on 3.4 prints no warnings from Geomash or its runtime deps. Gems that leave Ruby's default set and are needed at runtime are declared explicitly in the gemspec.
3. **stringex:** it is only used for `String#to_ascii`, and it loads `ostruct`, which triggers a Ruby 3.4 warning. Replace it with a small Geomash helper that folds accents (`Geomash::Text.ascii`), and remove the dependency. Behaviour on Latin-script place names must match stringex, pinned by a characterization test. Non-Latin strings must never fold to equal placeholder strings (no `"???" == "???"` matches).
4. **Cache:** `Geomash::Cache` is a thin pass-through to any `ActiveSupport::Cache::Store`, which is already thread-safe. It keeps a tiny in-process single-flight guard, so that only one thread fetches a cold key and the others reuse the result. The store is pluggable:
   - `Geomash.cache_store=` accepts a store instance, or the same arguments as `ActiveSupport::Cache.lookup_store` (for example `:memory_store`, `[:redis_cache_store, { url: ... }]`).
   - The config key `cache_store` accepts a store name. `memory` stays accepted.
   - The default stays `Rails.cache`, or an in-process `MemoryStore` without Rails.
   - The public methods (`fetch`, `read`, `write`, `delete`, `key`, `store`, `enabled?`, `default_ttl`, `empty_ttl`) and the key format `geomash/v1/<ns>/<sha256>` are unchanged.
5. **Public API stays stable:** every public method and constant of `Constants`, `Geonames`, `Standardizer`, `TownLookup`, `Parser`, `TGN` and `Geomash` keeps its name, arity and return shape. A renamed method gets a delegating alias. A constant that Geomash itself no longer uses is kept, frozen, and marked with `deprecate_constant`. Internals may be rewritten freely. `Geomash::Getty::*` is new in 0.6.0 and unreleased, so it may be reshaped.
6. **Getty consolidation:**
   - One `Getty::Vocab` module holds every Getty/AAT identifier, the id/URL patterns, the place URL, and the AAT→`hier_geo` place-type table (it absorbs `PlaceTypeMap`).
   - No other Getty file defines an AAT id, a TGN/AAT id regex or the place URL.
   - Internal constants are `private_constant`.
7. **Flagged fixes in scope:**
   - `Standardizer` no longer uses `Fixnum`, which raises on Ruby 3.2 and later, or `ActionView`, which is absent without Rails.
   - RuboCop is pinned to `~> 1.93.0`.
   - Getty 3xx: the client follows at most one redirect, and only when `Location` is `https://data.getty.edu/vocab/tgn/<digits>` (a replaced or merged id). Any other 3xx is treated as not-found, so it is negatively cached and never logged as an outage.
8. **Out of scope:** the Mapquest `iso_short_name` comparison bug (owner deferred), Geonames moving to HTTPS, and `Parser` internals (beyond what removing stringex requires).

## 3. Constraints

- The output contract of `get_tgn_data`, `tgn_id_from_geo_hash` and `Geomash.parse` is byte-for-byte unchanged on the recorded cassettes. Existing tests change only where they reference a renamed internal Getty constant or class.
- No real HTTP. No cassette re-recording in this round.
- No credentials. No vulnerability or attack-surface wording in committed files.
- Tests and RuboCop pass on Ruby 3.3 and 3.4, and on Rails 7.2, 8.0 and 8.1 (the appraisals).
- The assistant may commit on the branch, but never pushes or opens PRs. The owner's uncommitted `CLAUDE.md` edits are left for the owner, unless a task must edit `CLAUDE.md`.
