# CLAUDE.md

@docs/AGENTS.md

The imported guide above holds the rules, commands, tests and gotchas. Component-level architecture is in
`docs/superpowers/notes/architecture.md`.

## Overview

Geomash is a plain-Ruby gem (Rails optional) that turns free-text places (addresses, "Paris, France", LCSH subjects
like "Women--Employment--Massachusetts--Holyoke") into one normalized hash (city, state, country, street, coordinates,
standardized term) and matches it to Getty TGN and Geonames IDs. It can also fetch a TGN place's coordinates and
hierarchy from Getty's public Linked Art and SPARQL endpoints (`TGN.get_tgn_data`; Getty-only, no alternative backend),
and it caches Getty and Geonames answers through any `ActiveSupport::Cache` store.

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
`TownLookup`. What each one does is in the architecture notes.
