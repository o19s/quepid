---
name: run-experiment
description: Run a search-tuning experiment on a Quepid case — record a baseline, change one setting in a new try, run the case on the server, compare per-query scores against the baseline, and keep the best try. Use when asked to tune, improve, A/B or experiment with a case's query parameters, fields, rows or search endpoint.
---

# Run an experiment

You orchestrate Quepid: create tries, start runs, read scores. You never rate documents
(`rate_document`, `delete_rating` are off limits here). Where unrated documents make a score
unreliable, say so and list them for a person to rate in Quepid.

Ask before each `create_try` and `run_case_evaluation`, unless the user already agreed to a
number of iterations.

## 1. Baseline

1. Pick the case (`case`, as in the `diagnose-case` skill) and its scorer (`scorer` `name`
   gives the metric and k; default k = 10).
2. Read the current try: `try` → `{"$match": {"case": <case id>}}`, `{"$sort": {"try_number": -1}}`,
   `{"$limit": 1}`. Show `query_params`, `field_spec`, `number_of_rows`, `search_endpoint`.
3. Find its newest finished run: `snapshot` → `$match` `case` and `try` = that try's `id`,
   `$sort` `id` desc. If none is named `Fetch [COMPLETED]`, start one with `run_case_evaluation`
   and wait for it (step 3).
4. **Write the baseline into the conversation**: snapshot id, case score (mean of non-null
   `snapshot_query.score`) and every query's score (`snapshot_query` with a `$lookup` on `query`
   for `query_text`, `{"$limit": 1000}`: without a `$limit` only 100 rows come back). Quepid keeps only the first and the 10 newest snapshots per case, so the
   baseline snapshot can be deleted during a long session; your copy is what you compare with.
5. Note judging gaps: unrated documents in the top k (`snapshot_doc`, `"rated_only": false`,
   `"rating": null`, `position` ≤ k). A query whose top k is mostly unrated cannot show a gain.

## 2. Change one thing

Look at the worst queries and the try, then propose **one** change and why, e.g. a field boost,
a different `qf`/`mm`, a phrase boost, more rows, another query parser, another search endpoint.
One change per try, so a score difference has one cause.

`create_try` with `case_id` and only the settings that change; the rest is copied from
`parent_try_number` (default: the latest try). Name it after the change (`name`). Use only an
existing `search_endpoint_id`; never invent endpoints.

## 3. Run and wait

`run_case_evaluation` with `case_id` and the new `try_number`. It returns at once with a `poll`
hint: query `snapshot` with that `$match`, `$sort` `{"id": -1}`, `$limit` 1.

- Name `Fetch [BEGUN]` / `[PREPARE_SCORE]` / `[CHECKING ...]`: still running; check again.
- `Fetch [COMPLETED]`: done.
- No snapshot after a minute or two: the background worker may not be running (`bin/jobs`), or
  other runs are queued (at most two run at once). Tell the user rather than polling forever.

## 4. Compare

Fetch the new snapshot's per-query scores the same way as the baseline and report:

- case score: baseline → new (delta);
- wins / losses / ties per query (|delta| < 0.01 is a tie), and the 5 biggest movers each way;
- queries that started failing (`response_status` not 200) or returning 0 results;
- the try diff (old vs. new settings);
- whether the movers' top k is well rated: a "gain" on mostly unrated documents is not evidence.

## 5. Iterate or stop

Keep the better try as the parent of the next change, or go back to the baseline try if the change
lost. Stop after the agreed number of iterations, when two changes in a row do not help, or when
the user says so.

## 6. Report

The best try (number, name, settings, case score vs. baseline), what each try changed and what it
did, and the documents to rate in Quepid before trusting the result. Quepid opens a case on its
newest try: if the best try is an older one, offer a final `create_try` with `parent_try_number`
set to it, so the case opens on the winner. Don't delete or archive anything.
