---
name: run-experiment
description: Run search-tuning experiments on a Quepid case toward a stated goal — agree the contract, diagnose why queries fail, test one hypothesis per try on the server, and judge each result with paired evidence and a holdout. Use when asked to tune, improve, A/B or experiment with a case's query parameters, fields, rows or search endpoint.
---

# Run an experiment

You orchestrate Quepid: read runs, create tries, start runs and judges, compare scores. Quepid's
judges rate documents; you never call `rate_document` or `delete_rating` here, and you judge no
document from its text. A result is a **win** only when it survives the evidence rules at the end,
not when its mean is higher.

Ask before each write (`create_try`, `run_case_evaluation`, `populate_book`, `run_book_judges`),
unless the contract (step 1) already granted a budget.

## 1. Contract

Restate the request as a contract and show it before any write:

- **Case** and **scorer** (`list_cases`, `list_scorers`: the scorer `name` gives metric and k;
  default k = 10). Read its code (`get_scorer`) and say what it computes when that differs from
  the name: Quepid's `nDCG@10` takes its ideal over every rated document, not the best k, so a
  query with hundreds of relevant documents cannot score above a few percent.
- **Target**: relative or absolute, on the **full case score** against the baseline (step 3).
  "3%" on 0.1577 means ≥ 0.1624.
- **Budget**: one experiment = one completed run. A run that fails because the endpoint or worker
  was down is re-run free; so are baseline re-runs after judging (step 5) and the final "open on
  winner" try (step 9).
- **Allowed changes**, each classified for this case's endpoint (`list_search_endpoints`, the
  try's `query_params`):
  - *query-time*: a try can change it (field weights, match strictness, phrase or rescore weights,
    rows, another existing endpoint);
  - *index-time*: needs index settings or a reindex (analyzers; similarity such as BM25 k1/b on
    most engines), out of reach of `create_try`;
  - *unsupported*: the endpoint lacks the feature (hybrid weights on a lexical-only endpoint).
  Index-time and unsupported changes are out of scope; list them in the contract.
- **Detectable effect**: the smallest case-score change these queries can show (Evidence rules).
  If the target is below it, say so now: the outcome can at best be "met on the point estimate".
- **Query mix**: which kinds of search the queries cover (`list_queries`: brand or model number,
  vague, misspelled, long). A result speaks only for the kinds present; name the missing ones.

Done when the user has the contract and every open reading (target type, budget counting) has an
answer. A request that already fixes them needs only the restated contract.

## 2. History

`list_tries` with `case_id` and `limit` 1000, and `list_snapshots` with `case_id`. Tabulate every
try that has a completed snapshot: try number, name, what it changed versus its parent, case score.
Done when every completed try is in the table. Spend no budget on a change the table already tested.

## 3. Baseline

The **baseline** is the best completed try in the history, or the try the user names.

1. **Canary**: if its newest snapshot is not `Fetch [COMPLETED]`, or the endpoint has not answered
   today, run it once (step 6) and watch it finish before queuing anything else.
2. **Capture** into the conversation: Quepid keeps only the first and the 10 newest snapshots of a
   case, so a session of more than ~9 runs prunes the baseline snapshot.
   - per-query scores (`get_snapshot_scores`);
   - the top k (`get_snapshot_docs` with `k` and `limit` 1000, in batches of ~25 `query_ids` so
     each answer stays small), kept as `query_id → [doc_id, rating]` by position;
   - the **unrated share**: rows with `rating` null / all rows.
3. **Split** the queries before reading any new result: **tune** half (even `query_id`), **holdout**
   half (odd `query_id`).

Done when the baseline's per-query scores, top k, unrated share and split are written down.

## 4. Diagnose

Follow the `diagnose-case` skill on the baseline snapshot, then for the 10–15 worst well-rated
tune-half queries decide:

- **Recall or ranking**: `list_ratings` for the query (`rating` > 0) against its top k. Relevant
  documents absent from the top k → recall; present but low → ranking.
- **Judging gap**: the top k is mostly unrated, so no change can show a gain → step 5.
- What ranks above the relevant documents: `list_query_doc_pairs` with `include_document_fields`
  shows a book pair's displayed fields, where the case has a book.

Group the queries into **failure types**, each mapped to a change family:

| Failure type | Change family |
|---|---|
| relevant docs not retrieved, long queries | looser match strictness (`mm` / `minimum_should_match`) |
| relevant docs not retrieved, terms only in a secondary field | add the field or raise its weight |
| irrelevant docs above relevant, matching on a long or noisy field | lower that field's weight |
| right words, wrong order (phrase intent) | phrase boost, rescore weight or window |
| brand or model-number queries | weight on the identifier fields |
| results from the wrong category | category field weight |
| misspelled queries miss | typo tolerance (fuzzy matching, spellcheck) where the endpoint has it |
| popular items ranked below obscure ones | popularity boost on an indexed field (index-time if the field is missing) |

Done when every diagnosed query has a failure type or "judging gap", and every failure type has a
**hypothesis**: one change, and which queries should move which way.

## 5. Judge the gaps

Unrated documents count as irrelevant, so a gap can hide or fake a win. Ask first: judging spends
the judges' LLM calls and changes the case's ratings, which moves the baseline score.

A case's ratings are written from its book's judgements. Human labels that live only in the case
(imported, or rated before the case had a book) are replaced by an AI judge's verdict unless the
book holds them as judgements and ranks humans first. Protect them before any judge runs:

1. **Human labels into the book**: `copy_case_ratings_to_book` with `dry_run` first. Ratings changed
   after their import were rewritten by an earlier judge sync; pass `unchanged_since` (the import
   time) to leave those out, and report them as lost labels.
2. **Humans first**: `update_book` with `judgement_merge_tiers` `human,ai`, so an AI verdict only
   fills documents no human rated. Set it before step 1 when the book already has AI judgements.
3. `populate_book` with `case_id` and the snapshot: its top k becomes the book's query/doc pairs.
   Set the book's `rank_depth` to k (`update_book`): judges then take only pairs ranked within k,
   not the copied labels, which have no rank.
4. `run_book_judges` with the book (AI judges set to auto-run may already have started).
5. Poll `book_judging_status` until `populating` is false and no judge is `running`.
6. Re-run the baseline (free) and re-capture step 3; compare only runs scored on the same ratings.
7. **Check the AI judge against people**: page `list_judgements` for the book (`after_id`,
   `limit`), skipping null ratings. On pairs judged by both a person and an AI judge (`user_id` =
   an `ai_judge_id` from `book_judging_status`), report exact agreement and, on a graded scale,
   agreement within one grade. Below 80% (within one grade on a graded scale) the judge **agrees
   poorly**; with fewer than ~30 shared pairs it is **unchecked**, a caveat for the report.

Judge between rounds, never in the middle of one. No book, or no AI judge: list the unrated
documents for a person to rate in Quepid and carry on. Done when the gap is judged or listed.

## 6. Run

For each hypothesis, `create_try` off the baseline with **one** change, named after it; write the
hypothesis next to the try number before the run. Use only existing `search_endpoint_id`s.

`run_case_evaluation` with `case_id` and `try_number`; poll `list_snapshots` with that
`try_number` and `limit` 1. Only a snapshot with an id above the returned `after_snapshot_id` is
the new run.

- `[BEGUN]` / `[PREPARE_SCORE]` / `[CHECKING ...]`: running.
- `Fetch [COMPLETED]`: done.
- **Stalled**: no snapshot, or the same `[BEGUN]` across polls a few minutes apart: the endpoint is
  unreachable or the worker stopped. Stop queuing, tell the user, re-run free once it is fixed.
  Stalled snapshots may still count toward the 10 Quepid keeps.

Work in rounds:

- **screening**: up to ~5 single-change tries off the baseline, one per hypothesis. When failure
  types compete for the budget, take field weights first, then boosts, then match strictness,
  unless the diagnosis ranks one higher.
- **refine**: for a numeric setting whose change won (a field weight, `mm`, a rescore weight), try
  2–3 more values on the winning side, e.g. half and double the step, each off the winning try's
  parent with only that value changed. Keep a `value → tune score` table and put each next value
  between the two best. At most 3 values per setting, counted in the budget; finish one setting
  before refining the next. A refine round that beats nothing still leaves its setting's winner in
  place and does not count toward step 7's stop rule. This is the small-budget stand-in for
  Bayesian optimisation (below).
- **combine**: stack the refined winners.

Keep the last 1–2 runs of the budget for step 8. Done when every try of the round has a completed
snapshot.

## 7. Compare

For each new run, against the baseline, on the **tune** half:

- tune score: baseline → new (delta), with the evidence verdict;
- per query: wins / losses / ties (|delta| < 0.01 is a tie), and the 5 biggest movers each way;
- the hypothesis: did the predicted queries move the predicted way?
- queries that started failing (`response_status` not 200) or returning 0 results;
- unrated share of the new top k versus the baseline's.

The next round's parent is the best tune-half winner, or the baseline when nothing won. Stop when
the budget is spent, two rounds in a row produce no win, or the user says so. Done when every run of
the round has its row.

## 8. Confirm

Read the best winner's **holdout** half against the baseline's, once. It is **confirmed** when its
holdout delta is positive and its holdout wins outnumber its losses. Then report its full case
score against the target. Done when the winner is confirmed or reported as tuned to the tune half.

## 9. Report

- the contract, with the budget spent per try;
- the history table extended with every new try: hypothesis, change, tune delta, verdict;
- the best try: number, name, settings; tune, holdout and full case score versus baseline;
- the outcome: **met** (confirmed, full score over target, beyond the detectable effect),
  **met on the point estimate** (over target but not confirmed, inside noise, or AI judging ran in
  step 5 with a judge that agrees poorly), or **not met**; name an unchecked judge as a caveat;
- confirmed is offline: the change still needs an online test on a share of real traffic before a
  full rollout, which Quepid does not run;
- out-of-scope allowed changes and why; judging done (pairs, judges) and gaps left.

Quepid opens a case on its newest try: if the best try is older, offer a final `create_try` with
`parent_try_number` set to it. Don't delete or archive anything.

## Evidence rules

Computed from per-query scores already fetched:

- **Paired**: compare the same queries in both runs, never two means over different query sets.
- **Noise**: a paired bootstrap of the mean delta (resample queries with replacement, 2000 rounds).
  A win when the 95% interval lies above 0, a loss when below, otherwise **noise**.
- **Detectable effect**: half the width of that interval for two existing snapshots of neighbouring
  tries in the history; with ~100 queries it is often larger than a few percent.
- **Winner's curse**: the best of many tries on the same queries beats the baseline by chance. The
  holdout is the answer; report how many tries the winner was picked from, refine runs included.
- **Unrated drift**: a delta that comes with a higher unrated share is not evidence until the gap
  is judged.

## Why not Bayesian optimisation

Bayesian optimisation fits a model of score over the settings and runs next where improvement is
most likely; it suits tuning many interacting dials in far fewer runs than a grid. It is not used
here: the budget is a handful of user-approved runs while a model over several settings needs tens;
no tool fits one, so the agent would only guess its shape; and every extra run on the tune half
feeds the winner's curse, so gains below the detectable effect cannot be told from fitting the tune
queries. A server-side sweep tool, or an external optimiser with a budget of tens of runs scored on
the tune half and confirmed once on the holdout, would make it worthwhile.
