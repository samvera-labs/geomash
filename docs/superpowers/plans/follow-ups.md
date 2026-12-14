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

## Mapquest US comparison bug (owner deferred)

`Parser.parse_mapquest_api` compares the country name against `iso_short_name` in a way
that misses the US. One test is skipped for it. Decide and fix together with the
parser work.

## Geonames

* The Geonames https certificate does not verify from the dev machine, so the gem
  keeps plain `http://api.geonames.org` (the username is therefore sent unencrypted;
  use an account that is fine with that). TLS verification is deliberately never
  switched off. Revisit if Geonames fixes the certificate.
* Re-recording the Geonames cassettes: `GEONAMES_USERNAME=... bundle exec rake geonames:record`
  (real, throttled requests; the default suite replays them offline).
