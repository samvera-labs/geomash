# Follow-ups (not yet scheduled)

Open items found after the 0.6.0 refactor round. Nothing here blocks the release.

## Standardizer.parse_for_geographic_term is too aggressive

`Geomash.parse(term, true)` first runs `Standardizer.parse_for_geographic_term`. For
some inputs it keeps or drops more of the subject than a person would. This predates
0.6.0 (the logic was carried over unchanged). It needs a proper debugging and
refactoring pass, not point fixes:

1. Collect failing inputs here (term, what came back, what should have come back).
2. Turn them into characterization tests in `test/standardizer_test.rb`.
3. Then refactor the method, which today is spread over `Standardizer` and
   `Standardizer::PlaceNames`.

Failing inputs so far: none recorded yet.

## TGN lookup: a state name that matches several places

`Getty::IdLookup#find_state` takes the first id the state search returns. When the name matches
more than one first-level place, the city search then runs under the wrong one and finds nothing.
Example: "Naroden Etnografski Muzeĭ (Sofia, Bulgaria)" parses with state "Sofia", which matches two
provinces (TGN 7018763 and 7018759); the city (7009977) is under the second, so only the province
7018763 resolves, and `test_parse_with_flag` records that. A fix would try the city search under each
candidate state, at the cost of extra SPARQL requests when the first attempt finds nothing.

## Mapquest: deprecated, removal decision pending

Mapquest support is now deprecated (`Geomash.deprecator` warns once per process when a
`mapquest_key` is configured and a Mapquest request is made; behaviour is unchanged).
The owner has not decided whether to remove it.

While that is pending, the US comparison bug stays unfixed: `Parser.parse_mapquest_api`
compares the country name against `iso_short_name` in a way that misses the US with the
countries gem 8.x. One test is skipped for it. If Mapquest is removed, the bug goes with
it; if it is kept, fix it then.

## Geonames

* The Geonames https certificate does not verify, so the gem uses `http://api.geonames.org`.
  TLS verification is deliberately never switched off. Revisit if the certificate is fixed.
* Re-record the cassettes with `GEONAMES_USERNAME=... bundle exec rake geonames:record`.
