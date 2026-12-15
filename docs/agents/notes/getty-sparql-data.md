# What the Getty SPARQL data looks like

Findings from querying Getty's live endpoint while building `Geomash::Getty::Sparql`
(`lib/geomash/getty/sparql.rb`) and `Getty::AncestorResolver` / `Getty::IdLookup`. They explain why the queries
are shaped the way they are. Getty's data can change, so re-check these before relying on them, and record any
difference here.

## The data model

Getty's SPARQL data is CIDOC-CRM shaped. A place (`tgn:<id>`) carries:

| Property | Holds |
|---|---|
| `rdfs:label` | The preferred label in the place's own language, one per place, no language tag |
| `crm:P190_has_symbolic_content` | The numeric TGN id (an `xsd:integer`) |
| `crm:P89_falls_within` | Parents. A place can have several (the United States also falls within a trade-agreement node) |
| `crm:P168_place_is_defined_by` | A WKT point |
| `crm:P1_is_identified_by` | Its own id node plus one Name node per term (`tgn:term/<n>`) |
| `crm:P2_has_type` | AAT concepts. Place types are mixed in with unrelated classifications such as "physical features" or "Getty Vocabularies Identifier" |

## Ancestors query (`Sparql.ancestors_query`)

- `crm:P89_falls_within+` walks every ancestor in one query. It follows every parent, so non-geographic branches come
  back too ("North American Free Trade Agreement", "Top of the TGN hierarchy") and their types are not `hier_geo`
  types. The `?parent` column lets the caller follow the chain upward from the place's own parent and ignore them.
- `?type crm:P2_has_type aat:<place types concept>` (`Vocab::PLACE_TYPES`) keeps only real place types and drops the
  unrelated classifications.
- A place can have several place types (Florida: a state type and a general-area type), so an ancestor can appear in
  several rows. The endpoint does not say which type is the preferred one: the "preferred" assignments
  (`Vocab::PREFERRED_PLACE_TYPE`) exist only as blank nodes with no link to the place or the type. A caller that
  needs one type per ancestor has to choose it.
- `rdfs:label` is the preferred name in the place's own language (Italia, Zhongguo, Iritriyā). The English preferred
  name (Italy, China, Eritrea) is a separate Name node: language English (`crm:P72_has_language`) with a
  preferred-term attribution (`crm:P140i_was_attributed_by`); other English names have none. It is optional, so
  `?label_en` can be unbound.
- Row order is arbitrary, and an ancestor with no place type matching the join does not appear.

## Place search query (`Sparql.place_search_query`)

- The numeric id is `crm:P190_has_symbolic_content` on the place.
- `crm:P2_has_type` lists unrelated classifications next to the place type, so the type is matched with
  `FILTER(?type IN (...))`. A place also matches on a non-preferred type, which cannot be told apart from the
  preferred one.
- Preferred label only: `?place rdfs:label ?l`. Any label: the Name nodes under `crm:P1_is_identified_by`, each with
  its text in `crm:P190_has_symbolic_content` (the preferred Name has the same text as `rdfs:label`; the place's id
  node is reachable this way too, which is harmless for text that is not all digits). Matching an alternate name was
  confirmed against Getty (Atlanta within Michigan), but only with the narrow `within` of a state.
- Cost is dominated by the label scan and the descendant path. With `within` as large as a whole country a query can
  take tens of seconds, so pass the narrowest ancestor known (a state rather than the country). A `VALUES` list of
  label spellings instead of the filter was not faster.
- `max_depth` (1 to 5) limits the `within` walk to that many parent steps instead of every level below the ancestor.
  Under a whole country this keeps the search fast: the unbounded walk over the United States did not finish in
  45 seconds even for a state label, while the states are only one step below it.
- Results are unordered, and several places can share a label, hence the small `LIMIT`.
