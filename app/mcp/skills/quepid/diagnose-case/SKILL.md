---
name: diagnose-case
description: Diagnose the search quality of one Quepid case from its latest run — worst queries, failed or empty searches, unrated documents in the top results, and change since the previous run — and end with a prioritized list of what to fix. Use when asked how a case is doing, which queries are bad, why a score dropped, or what to work on next. Read-only.
---

# Diagnose a case

Read-only: never call a write tool from this skill. You report what Quepid shows; Quepid's judges
rate documents, never you. Unrated documents are a judging gap for the case's book (below).

## 1. Pick the case

If the user named no case, list their recent ones (`list_cases` with `limit` 10: `id`,
`case_name`, `query_count`, `scorer_id`, `last_try_number`) and ask.

Then find the case's scorer in `list_scorers` (`id` = the case's `scorer_id`): its `name` tells
the metric and depth (e.g. `nDCG@10` → k = 10; default k = 10) and `scale` the rating scale.

## 2. Find the run to diagnose

`list_snapshots` with `case_id` and `limit` 5 (newest first). Use the newest snapshot. Note its
`try_number` and `created_at`, and keep the one before it for step 6.

- No snapshot: say the case has never been run and stop. Running it is the `run-experiment` skill.
- A name ending in `[BEGUN]` or `[PREPARE_SCORE]` means a server run is still going: say so and
  use the newest snapshot that is not in progress.

## 3. Per-query scores

`get_snapshot_scores` with `snapshot_id`: one row per query with `query_id`, `query_text`,
`score`, `number_of_results` and `response_status`. From these rows work out:
- **Case score**: mean of non-null `score`.
- **Failed searches**: `response_status` not 200 (or null with `number_of_results` 0).
- **Zero results**: `number_of_results` = 0 with status 200.
- **Unscored**: `score` null.
- **Worst queries**: the 10 lowest scores.

`number_of_results` counts documents fetched (at most the try's rows), not total hits.

## 4. Rating coverage of the top k

`get_snapshot_docs` with `snapshot_id`, `k` and `limit` 1000 lists the documents the searches
returned in the top k (`query_id`, `doc_id`, `position`, `rating`):

- Counts per query: count its rows per `query_id`, and those with `rating` null for the unrated.
- Unrated docs of the worst queries: add `unrated_only` true and `query_ids` [<query ids>].

Without `limit` only 100 rows come back: always set it. If exactly 1000 rows come back there may
be more: ask again per batch of `query_ids`.

`rating` is today's rating of the document, so coverage reflects ratings added after the run too.
A low score with many unrated documents in the top k is a judging gap, not necessarily a ranking
problem: say which one it is per query.

## 5. Look at the worst queries

For the 3–5 worst queries that are well rated, show their top k (`doc_id`, `position`, `rating`)
so the user sees what ranks above the relevant documents. Where a query has rated documents that
are missing from the top k, find them with `list_ratings` (`query_id`; `rating` > 0) and say
they were not retrieved or ranked too low.

## 6. Change since the previous run

If there is a previous snapshot, repeat step 3 for it and compare per query: case score delta,
queries that got better or worse by more than 0.1, queries that started failing. If the two
snapshots used different tries, show what changed between them (`list_tries` for the case:
`query_params`, `field_spec`, `number_of_rows`, `search_endpoint_id`, `curator_vars`).

## 7. Report

Short, in this order:

1. One line: case, scorer, snapshot (date, try), case score, and the delta vs. the previous run.
2. **Broken**: failed and zero-result queries (fix these first — they score 0 regardless of tuning).
3. **Judging gaps**: queries whose top k is mostly unrated, with the doc ids. Where the case has a
   book with an AI judge, offer to have Quepid judge them (`populate_book`, then `run_book_judges`;
   see `run-experiment` step 5); otherwise a person rates them in Quepid.
4. **Ranking problems**: worst well-rated queries, with what ranks above the relevant documents.
5. **Next steps**, prioritized. Offer `run-experiment` for a ranking change.

Give ids (case, snapshot, try, query) so the user can find them in Quepid.
