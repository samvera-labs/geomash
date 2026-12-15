# Assertion value changes (Getty data, not Geomash logic)

Each row is an assertion whose expected value changed because Getty's current
TGN data differs from the SKOS-era data the original test was written against.
Hash keys and shape are unchanged.

| TGN id | field | old | new | reason |
|---|---|---|---|---|
| 1089719 (Asmara) | `hier_geo[:region]` | `Central` | `Ma’ākel` | The region (TGN 7594883) now has the preferred term "Ma’ākel"; "Central" is only a non-preferred name in Getty's current record. |

## Other value changes (not test assertions)

| Where | field | old | new | reason |
|---|---|---|---|---|
| `TGN.tgn_id_from_geo_hash` result | `:rdf` | `https://vocab.getty.edu/tgn/<id>.rdf` | `https://data.getty.edu/vocab/tgn/<id>` | The old `.rdf` URL now answers 404 (checked with one HEAD request on 2026-12-08). The new URL is the place's JSON-LD document, the one `get_tgn_data` reads. The key is unchanged; callers that follow the URL get JSON-LD instead of RDF/XML. |
| `TownLookup.state_town_lookup('MA', 'Wareham')` | returned TGN id | `2050814` (Ware) | `2050815` (Wareham) | The old code ranked matches by word count and a tie went to the first town in the list, so Ware beat Wareham. The longest matching name now wins ("East Boston" over "Boston"). |

## Unmatched ID lookups

None. All 17 TGN ids the old `test/geomash_test.rb` expected (7007517, 2049596,
7003321, 7003692, 7012149, 7010587, 7013445, 7007567, 7013962, 7015002, 1000145,
1000120, 2051159, 7000299, 7002448, 7001069, 7032056) are found by
`tgn_id_from_geo_hash` on Getty's current data (`test/tgn_lookup_test.rb`).

Notes on the inputs, which are hand-built geo hashes (the geocoder step is
Task 10):

- 7003321 is the city of Vienna. Getty has no neighborhood called
  "Rudolfsheim-Fünfhaus" under it, so the lookup stops at depth 3 with
  `original_string_differs` true. The old test never asserted the depth.
- 7001069 (Ho Chi Minh City) is found through the state "Hồ Chí Minh", which is
  a municipality (TGN 7001063) whose preferred name is now "Thành Phố Hồ Chí
  Minh"; "Hồ Chí Minh" is an alternate name, so it needs the any-label search.
- Tokyo, Japan still stops at the country (1000120), as before.

## Known limits

- **State-search depth cap.** A first-level division is searched at most 1 step
  below the United States and 2 steps below any other country, not at any
  depth (timings: `notes/getty-sparql-data.md`, `max_depth`; 2 steps below Germany took about 16 s). A
  state-type place deeper than the cap (possible where the first-level divisions
  are island groups or regions, for example Japan) is reported as not found: the
  lookup then stops at the country with `original_string_differs` true and no
  city is searched. `IdLookup::US_STATE_DEPTH` and `OTHER_STATE_DEPTH` are
  pinned by a unit test.
- **Large countries without a state.** A city lookup with no `state_part` is
  searched below the whole country. In a very large country this can exceed the
  45 s SPARQL timeout; the whole lookup then returns nil (errors are not
  cached, so a later call tries again).
- **Result rows.** `IdLookup` takes the first row whose `?id` is all digits. An
  any-label search also returns rows carrying a Name node's text as `?id`; a
  `FILTER(ISNUMERIC(?id))` in the query would be cleaner, but is deferred
  because it changes every recorded query. With `LIMIT 5`, many such rows could
  crowd out the real id.

## geomash_test

`test/geomash_test.rb` now runs offline: the three Parser entry points are
stubbed with the hand-written hashes in `test/fixtures/parser_results.yml`, TGN
lookups replay `test/cassettes/geomash/*.yml`, Geonames answers are canned XML.

**Changed assertions (TGN ids / hash values): none.** Every TGN id, depth flag
and city/state/country/neighborhood/street assertion of the old test is kept and
met on Getty's current data (the ids are listed under "Unmatched ID lookups"
above; Fenway also expects 7013445). **Unmatched: none.**

What did change, none of it a Getty value:

| Where | change | reason |
|---|---|---|
| city/state/country parts | now the fixture's values | The old assertions recorded a live geocoder's opinion (for example Google's "Hauts-de-France", and "Baden-Wurttemberg" without the umlaut). The fixture uses exactly the value the old assertion expected, so the assertion text is unchanged. |
| Geonames ids (`6254926`, `4933002`, ...) | replayed from canned XML | The old test asked live Geonames. The ids are the ones the old test expected, served by `test/fixtures/geonames/search_<id>.xml`; they are not re-checked against Geonames' current data. |
| `if geonames_username != '<username>'` modifiers | removed | The committed test config has a dummy `geonames_username`, so the Geonames assertions always run. |
| Vietnam, Fenway | Geonames assertions added (`1562822`, `4930956`) | These used to run an unasserted live Geonames call; the canned call is now asserted. |
| Baden-Württemberg | first TGN lookup (geocoder's umlaut-less spelling) recorded | Getty has no state labelled "baden-wurttemberg", so the first lookup stops at Germany (depth 1); the retry with the entered spelling finds 7003692 at depth 2, as the old test asserted. |
