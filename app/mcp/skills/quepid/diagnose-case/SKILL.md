---
name: diagnose-case
description: Diagnose the search quality of one Quepid case from its latest run — worst queries, failed or empty searches, unrated documents in the top results, and change since the previous run — and end with a prioritized list of what to fix. Use when asked how a case is doing, which queries are bad, why a score dropped, or what to work on next. Read-only.
---

# Diagnose a case

Read-only: never call a write tool from this skill. You report what Quepid shows; you do not
rate documents. Unrated documents are listed for a person to rate in Quepid.

## 1. Pick the case

If the user named no case, list their recent ones and ask:
`case` → `{"$match": {"archived": false}}`, `{"$sort": {"updated_at": -1}}`, `{"$limit": 10}`,
project `id`, `case_name`, `query_count`, `scorer_id`, `last_try_number`.

Then read the scorer (`scorer` `$match` on `id` = the case's `scorer_id`): its `name` tells the
metric and depth (e.g. `nDCG@10` → k = 10; default k = 10) and `scale` the rating scale.

## 2. Find the run to diagnose

`snapshot` → `{"$match": {"case": <case id>}}`, `{"$sort": {"id": -1}}`, `{"$limit": 5}`.
Use the newest snapshot. Note its `try` and `created_at`, and keep the one before it for step 6.

- No snapshot: say the case has never been run and stop. Running it is the `run-experiment` skill.
- A name ending in `[BEGUN]` or `[PREPARE_SCORE]` means a server run is still going: say so and
  use the newest snapshot that is not in progress.

## 3. Per-query scores

`snapshot_query` → `{"$match": {"snapshot": <id>}}`,
`{"$lookup": {"from": "query", "localField": "query", "foreignField": "_id", "as": "q"}}`,
project `score`, `number_of_results`, `response_status`, `"query_text": "$q.query_text"`,
`"query_id": "$q.id"`, `{"$limit": 1000}`.

From these rows work out:
- **Case score**: mean of non-null `score`.
- **Failed searches**: `response_status` not 200 (or null with `number_of_results` 0).
- **Zero results**: `number_of_results` = 0 with status 200.
- **Unscored**: `score` null.
- **Worst queries**: the 10 lowest scores.

`number_of_results` counts documents fetched (at most the try's rows), not total hits.

## 4. Rating coverage of the top k

`snapshot_doc` →
`{"$lookup": {"from": "snapshot_query", "localField": "snapshot_query", "foreignField": "_id", "as": "sq"}}`,
`{"$match": {"sq.snapshot": <id>, "rated_only": false, "position": {"$lte": <k>}}}`,
then either group for counts or list the gaps:

- Counts per query: `{"$group": {"_id": "$sq.query", "docs": {"$count": {}}}}` gives the docs in
  the top k; run it again with `"rating": null` added to the `$match` for the unrated ones.
- Unrated docs of the worst queries: add `"rating": null` and `"sq.query": {"$in": [<query ids>]}`
  to the `$match`, project `doc_id`, `position`, `"query": "$sq.query"`, sort by `position`,
  `{"$limit": 1000}`.

A pipeline without `$limit` returns 100 rows: always set one on row listings. `$group` is not cut
short (it errors past 1000 groups).

`rating` is today's rating of the document, so coverage reflects ratings added after the run too.
A low score with many unrated documents in the top k is a judging gap, not necessarily a ranking
problem: say which one it is per query.

## 5. Look at the worst queries

For the 3–5 worst queries that are well rated, show their top k (`doc_id`, `position`, `rating`)
so the user sees what ranks above the relevant documents. Where a query has rated documents that
are missing from the top k, find them in `rating` (`$match` `query` = the query id,
`rating` > 0) and say they were not retrieved or ranked too low.

## 6. Change since the previous run

If there is a previous snapshot, repeat step 3 for it and compare per query: case score delta,
queries that got better or worse by more than 0.1, queries that started failing. If the two
snapshots used different tries, show what changed between them (`try` `$match` on `case` and
`try_number` in the two numbers: `query_params`, `field_spec`, `number_of_rows`, `search_endpoint`).

## 7. Report

Short, in this order:

1. One line: case, scorer, snapshot (date, try), case score, and the delta vs. the previous run.
2. **Broken**: failed and zero-result queries (fix these first — they score 0 regardless of tuning).
3. **Judging gaps**: queries whose top k is mostly unrated, with the doc ids to rate in Quepid.
4. **Ranking problems**: worst well-rated queries, with what ranks above the relevant documents.
5. **Next steps**, prioritized. Offer `run-experiment` for a ranking change.

Give ids (case, snapshot, try, query) so the user can find them in Quepid.
