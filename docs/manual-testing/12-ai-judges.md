# Part 12: AI Judges

## Overview

AI Judges let an LLM stand in for a human judge. `AiJudge` is a `User` subclass with an owner, optional team sharing, provider settings and a system prompt. Assign it to a Book to run automatic judging ("Judge Judy").

## Test scenarios

### 12.1 Create an owned or team-shared AI Judge

- [ ] **Steps:**
  1. Open **AI Judges → Create AI Judge**, or **Create AI Judge** on a Team page (that team starts selected).
  2. Enter a Name; confirm **Test & Refine** appears. Leave teams unchecked for a private judge, or select teams to share it.
  3. Choose connections to different providers (the provider follows the connection). Confirm registry presets and help, provider-specific options and read-only fields. Switching between chat models and Jev replaces untouched stock prompts while retaining custom instructions.
  4. Choose a **Connection**; choosing one sets the provider. The **Llm Provider** field appears read-only once a connection is chosen, and stays hidden (with a "Choose a connection first" placeholder) until then. Only your own and instance-wide connections whose provider can judge are offered; create one under **Connections** first if you have none yet.
  5. Confirm the options are edited as fields only (there is no JSON tab). Clear Jev's **Minimum confidence**, save and reopen; confirm the old floor is cleared. There are no URL or timeout fields: they come from the connection.
  6. Review the System Prompt, test it as described in 12.4, then Save.
  7. Reload and confirm name, provider, prompt and sharing persist; the index shows the owner and teams.
- **Expected:** Top-level Save redirects to the judge form. Legacy nested team submissions return to the team. Successful mutations use Turbo-compatible redirects.
- **Edge cases:**
  - [ ] Blank name/prompt returns validation errors, retains entered values and team selections, and creates no judge.
  - [ ] AI judges never appear as human accounts (a judge is told apart by its type, not by a key).
  - [ ] Try to delete a connection that an AI judge uses: it's refused with "{connection} is used by 1 AI judge. Point them at another connection first."
  - [ ] A judge with no connection (the migration skipped judges with neither a key nor a URL, or its connection was destroyed outside the app; to set one up, clear `connection_id` on a disposable judge from a Rails console). On the AI judges list it has a **No connection** badge that opens its page. The judge's form hides its **Llm Provider** field and says to choose a connection; saving is refused until one is chosen, and choosing one saves the rest of the form's changes too. Until then it doesn't run: on a book it's assigned to, its ▶ is disabled with "Can't run: it has no connection (choose one on its page)", a direct run is refused with "AI Judge {name} can't run: it has no connection (choose one on its page).", auto-run and escalation skip it (the book settings warn "but {judge} won't be woken here: it has no connection…" on a judge that wakes it), and a run already queued stops with "Judging by {judge} stopped: it has no connection (choose one on its page)."
  - [ ] Saving without a connection is refused with the reason and creates no judge.

### 12.2 Edit / delete an AI Judge

Successful edits return to the AI Judges index and display **AI Judge was successfully updated.**, including updates submitted with team context. Validation failures keep the edit form and its entered values.

- [ ] **Steps:**
  1. From AI Judges or a team member list, edit an owned or team-shared judge.
  2. Change its name, prompt or provider; save and reload.
  3. Change selected teams; confirm only teams visible to you are changed. Existing sharing with other teams remains intact.
  4. From AI Judges, click Delete. Cancel first, then confirm deletion of a disposable judge without judgements.
- **Expected:** Edits persist. The confirmation dialog deletes the judge and returns to the index. Removing team membership remains available separately (Part 9.4).
- **Edge cases:**
  - [ ] A private judge belonging to another user cannot be viewed, edited or deleted (12.7).
  - [ ] A judge with existing judgements retains the existing deletion restriction.

### 12.3 Assign an AI Judge to a Book

- [ ] **Steps:**
  1. Open a new Book or an accessible Book's Settings. The book need not share a team with the judge.
  2. Select an AI judge you own or that is shared with one of your teams.
  3. Select a Rating Scale when required, save, reopen Settings and confirm the assignment remains checked.
- **Expected:** Overview shows the assigned judge's helping text. An eligible unassigned judge produces the Add AI Judge call-to-action. Eligibility belongs to the viewer; inaccessible judges are omitted, and existing hidden assignments survive a visible selection update.
- **Edge cases:**
  - [ ] Assign your private judge to a teamless owned book or to a book you can edit through team sharing.
  - [ ] Submitting an inaccessible judge ID is rejected without replacing existing assignments.

### 12.4 Test & Refine an AI Judge's prompt

- [ ] **Steps:**
  1. Open Create/Edit AI Judge, or Refine Prompt from a book's Judgement Stats.
  2. Confirm Test & Refine loads an editable sample pair from an accessible book (the selected book when provided).
  3. Click Change Query Doc Pair and confirm it loads another sample when available.
  4. Edit the unsaved prompt, active provider configuration and sample document, then Run Prompt.
  5. Confirm the busy indicator followed by rating/explanation; a zero rating must display.
  6. Reload without Save: judge configuration must revert to the saved values. Run Prompt must not create judges, pairs or judgements.
  7. Save explicitly and reload to verify persistence.
- **Expected:** Testing uses current form values and the selected book's rating scale; missing or off-scale ratings appear as Unrateable, using the same acceptance rules as a judging run. Samples respect the requesting user's book access. Legacy prompt routes remain compatible.
- **Edge cases:**
  - [ ] Malformed Document Fields or Options JSON produces a recoverable error; correct it and retry.
  - [ ] A provider failure re-enables Run Prompt and retains input for retry.
  - [ ] Without a book, switch between a Jev connection and an OpenAI connection; confirm Run Prompt is disabled only for Jev, until a scale is picked under **Rating scale to test with**. The picker shows for every provider.
  - [ ] An empty book uses a blank sample. Leaving the page during sampling must not update a disconnected form.

### 12.5 Trigger a judging run ("Judge Judy")

- [ ] **Steps:**
  1. From Overview, click the AI judge's **Judge documents** play button.
  2. In the "Judge Documents" modal, leave the default **Query Doc Pairs to Judge** count (10), click the submit button (labeled "Judge Documents").
  3. Confirm the redirect notice ("AI Judge {name} will start evaluating query/doc pairs.") and watch for live progress notifications on the book pages as the background job runs.
  4. Confirm afterward that up to the requested number of new judgements were created and attributed to the AI judge (fewer if the book ran out of unjudged pairs first).
  5. Repeat, but this time check **Judge All Pairs** — confirm the submit button's label changes live to **"Unleash the Kraken!!"** — and submit.
  6. Confirm the "kraken unleashed" celebratory modal/animation appears, and that the AI judge eventually works through every remaining unjudged pair in the book.
- **Expected:** Both the bounded run and the "judge everything" run complete correctly, with live progress feedback.
- **Edge cases:**
  - [ ] Simulate (or naturally trigger) the LLM failing to return a usable rating for a given pair — confirm that specific judgement is marked `unrateable` rather than the whole run erroring out.
  - [ ] Trigger a run when the book already has zero unjudged pairs left — confirm it completes immediately having processed 0, without error.
  - [ ] Confirm a run with no available pairs completes without new judgements; availability follows the book's selection strategy and Rank Depth.

### 12.6 AI Judge image options

- [ ] **Steps:**
  1. Create an OpenAI judge. Confirm **Judge with images** is checked by default.
  2. Turn it off, save and reopen; then turn it on, save and reopen. Confirm both choices persist.
  3. Select Ollama. Confirm the image checkbox is disabled and off, with a provider notice. Switch back to OpenAI and confirm your previous choice returns; save/reload with a text-only provider and repeat.
  4. Select TypeSafe Jev. Confirm the image checkbox is enabled and starts off even when OpenAI had it on. Tick it, switch back to OpenAI and confirm OpenAI's own earlier choice returns.
  5. On an OpenAI or Jev judge, open the collapsed **Advanced settings** section below Images. Confirm it holds Llm Model, Llm Api Version and Limit to scales for any provider (they are no longer in the main form), and that a bad Limit to scales value reopens it with the error. Confirm Image type offers URL and Base64 for OpenAI and is fixed to Base64 for Jev; Image dimensions takes the provider's range (Jev 280–1568, OpenAI 32–2048) and, when left blank, shows the recommended size as its placeholder and hint (Jev 300, OpenAI 768). The Advanced settings toggle shows a chevron that turns down when open. Confirm both fields are disabled while Judge with images is off, and dimensions is disabled while the type is URL. Save a value out of range (e.g. 279 on Jev) and confirm the save is refused with the Advanced section open; save a valid value and confirm it persists after reload. Confirm Image timeout (0.1–60 seconds in tenths, blank uses 0.3) is enabled only for Base64 images and that 90 is refused with the section open. Confirm a provider with nothing to pick (e.g. Anthropic) shows Advanced settings without the image rows.
- **Expected:** The saved option controls whether document images reach the judge. Ollama omits image content regardless of the saved option. Images are opt-in on Jev; Jev judges saved before this had the switch turned off by a migration. The Advanced settings are stored with the judge and refused when outside what the provider accepts. Text-only document fields remain available.
- **Edge cases:**
  - [ ] With images enabled, provide only `thumb`, or a relative `image` plus absolute `thumb`; confirm the absolute thumbnail is used. If both are absolute, prefer `image`.
  - [ ] With images disabled, confirm neither URL is sent as image content.
  - [ ] Jev with images on: Test & Refine a pair whose `image` is an absolute URL. Confirm the request carries the image as a base64 asset with the `TypeSafe-Danger-Zone-Images: true` header (fixture provider or a live key). Point `image` at a missing file or an SVG; confirm the judgement is still rated and its explanation ends with "[document image not sent: ...; judged on text only]". With a working image, the explanation ends with "[with document image, W×H]"; with images off, neither note appears.
  - [ ] OpenAI with Image type Base64: confirm the image is sent as a `data:image/jpeg;base64,` URL at the chosen (or recommended) size; with URL, the link is sent as before.

### 12.7 Escalate from one AI judge to an on-call judge

A judge can name a second judge to wake when it can't give a usable rating ("escalation", `docs/todo/escalating_judges.md`). The link lives on the judge, not on a book, and the judge it points at is **on call**: it doesn't have to be assigned to the book, it can't be started by hand, and it judges only the pairs handed to it. When the first judge's run ends, the on-call judge judges those pairs as a run of its own.

- [ ] **Steps:**
  1. Open **AI Judges**, edit a TypeSafe Jev judge, set **When unsure, wake** to an OpenAI judge, and set **Minimum confidence** to `1.0` (every answer falls below it, so every pair escalates). Save.
  2. Back on **AI Judges**, read the **Escalation** column, then open the OpenAI judge.
  3. Assign **only** the Jev judge to a book whose scale matches the OpenAI judge's prompt (the stock OpenAI prompt grades 0–3). Open the book's **Settings**, then the book overview, then **Judgement Stats**.
  4. Run the Jev judge on a handful of pairs (the ▶ button in Judge Activity opens **Judge Documents**; run 10).
  5. When it finishes, watch the OpenAI judge start judging on its own. When it finishes, open one of Jev's judgements from the run, follow the link, and open the OpenAI judgement.
  6. Try to start the OpenAI judge directly (it has no button; a crafted `PATCH .../run_judge_judy/<id>` should be refused).
  7. Set Jev's **Minimum confidence** back to blank and run Jev again.
- **Expected:**
  - The list shows "→ wakes {OpenAI judge}" on Jev and an **On call** badge on the OpenAI judge, whose edit page says "On call for {Jev}: this judge only rates pairs escalated to it."
  - The book's settings, Judge Activity and Judgement Stats show "wakes {OpenAI judge} when unsure" under Jev, and the OpenAI judge with **On call** and no ▶, even though it isn't assigned.
  - After step 5, every pair Jev judged has two judgements: Jev's unrateable one and the OpenAI judge's. Jev's judgement page says **Unrateable:** "Jev gave no usable rating, because its confidence (…) was below its minimum confidence of 1.0", and that the pair was **handed on**, with what the OpenAI judge did and a link. The OpenAI judgement says **Escalated:** with Jev's reason and a link back, and its explanation starts "Escalated from Jev, whose answer was unrateable: …".
  - Step 6 is refused with "AI Judge {name} is on call: it only judges pairs {Jev} escalates to it."
  - After step 7, nothing escalates: no new OpenAI judgements.
- **Edge cases:**
  - [ ] Try to close a loop (A wakes B, then set B to wake A): the save is refused with "would wake a judge that already escalates back to this one".
  - [ ] Delete the on-call judge (one with no judgements): the main judge's **When unsure, wake** goes back to Nobody. A judge that has judgements can't be deleted, and the AI Judges page says why.
  - [ ] As a user who can't see the woken judge, edit and save the main judge: the link is kept.
  - [ ] Book with a 0–1 scale and the stock 0–3 OpenAI prompt: the OpenAI judge's off-scale answers are marked unrateable, and its judgement page gives *its own* reason ("its rating wasn't one of the book's scale values"), not Jev's.
  - [ ] Cancel the on-call judge's run from Judge Activity mid-way: it stops; running Jev again later picks up the pairs it didn't reach.

### 12.8 Judge ownership and document access

- [ ] **Steps:**
  1. Create a private judge as user A. As unrelated user B, verify it is absent from index/book choices and direct show/edit/update/delete requests fail.
  2. Share it with a team containing B. Confirm B can use and edit it, while sharing with teams B cannot see survives B's update.
  3. Give A a private book with a distinctive document. As B, request a wizard sample without book context and with A's inaccessible book ID.
- **Expected:** Samples never expose A's private documents; judge sharing does not grant access to its owner's books. Confirm owned and team-shared access without requiring book and judge team overlap.

### 12.9 Automatic judging, cancellation and live synchronization

- [ ] **Steps:**
  1. Assign a judge, enable **Auto-run on new pairs**, set Rank Depth to 2, save and reload Settings.
  2. Keep Overview open and populate three ranked pairs from a linked case. Confirm automatic judging covers only eligible pairs, with live count/status/chart updates and ratings appearing in the linked case.
  3. Disable auto-run and clear Rank Depth. Add more pairs, run manually, open live progress and confirm **Stop Judging**. Wait for the provider's current response; confirm counts then stop increasing and saved case ratings remain after refresh.
  4. Force a provider failure. Check the Unrateable judgement's explanation in the non-compact Judgements view. Restore the provider and run again; confirm new successful judgements and synced ratings after refresh.
  5. Save a first human judgement from another tab. Confirm that human's row appears on the already-open Overview; delete their last judgement and confirm the row disappears. Repeat with a missed subscription to exercise polling recovery.
  6. While a bounded manual run is waiting for a provider response, add new eligible pairs with auto-run enabled. Confirm one automatic continuation waits, the manual run retains its requested limit, and the continuation judges the remaining pairs. During cancellation, a conflicting manual restart must not overlap the pending response.
- **Expected:** Only one run per book/judge proceeds at a time; conflicting manual launches still discard. Cancellation prevents subsequent iterations and cancels queued continuations; one in-flight provider response may still save, with the lock held until the worker exits. Failed job rows do not leave activity permanently running. Per-cell updates preserve mounted sparklines. Polling recovers missed/removed rows, and synchronization retains the existing no-feedback-loop contract.

  - [ ] In a linked case with automatic book population enabled, sync result A, then results A/B. Confirm book pairs retain A at position 1 and B at position 2; already-synced rows must not renumber later results.
  - [ ] Search a linked case with 101+ queries and automatic book population enabled. Confirm all new pairs are submitted together and appear after the queued job completes. While the book is busy, search again with new pairs: confirm a visible auto-sync error. While the error banner remains visible, open Tune Relevance and confirm Rerun stays visible and clickable, including with a wrapped banner at a narrow viewport. After the job finishes, use Rerun without dismissing the error or manually reloading; confirm one settings request per click and that the rejected pairs are submitted and persisted.
  - [ ] Add one query while automatic book population is enabled and the book is busy. Confirm successful search results refresh the new query's score badge and case score despite the visible auto-sync error. Repeat with the book available; confirm refreshed scores and successful submission. A search-engine failure must still show its error without submitting pairs.

### 12.10 TypeSafe Jev and provider acceptance rules

- [ ] **Steps:**
  1. Select TypeSafe Jev in Create/Edit AI Judge. Confirm Judging instructions, the Minimum confidence number field (0–1), fixed URL/model/version, and the Judge with images switch enabled and off (see 12.6).
  2. Without a book scale, confirm Run Prompt is disabled with guidance to open Refine Prompt from a book. A direct preview request without an accessible scale returns 422 without contacting the provider.
  3. Open Refine Prompt from a book with a nonstandard scale such as `[1, 3, 5]`. Confirm the displayed criteria and labels match the book. Run a judgement; confirm the fractional provider score maps to a scale value and the explanation records score, confidence and distribution.
  4. Set a confidence floor above the provider's confidence. Confirm Unrateable with the numeric explanation retained. Save/reload and confirm the confidence setting persists.
  5. Force a 401 or missing-answer response, then restore success and retry. Force a first 429/529 followed by success; confirm two requests and a usable result. Timeouts must not be retried.
- **Expected:** Provider selection controls the request dialect. Chat providers keep their existing routing/authentication and image behavior. Jev takes structured text and book criteria; preview remains unsaved, while judging jobs persist accepted or Unrateable judgements.
- **Coverage note:** Local fixture providers can verify the transport and failure matrix without external keys; distinguish this from a live TypeSafe service run.

### 12.11 Clone a team AI Judge

- [ ] **Steps:**
  1. Open `/teams/:team_id/ai_judges/:id/clone` for a judge shared with your team (the route is supported; no Clone button is provided).
  2. Confirm the unsaved form has `Clone of {name}`, the original prompt/provider settings and only the originating team checked, no connection chosen, and an error asking for one of your connections. Opening must not create a judge.
  3. Choose a connection, clear the system prompt and Save. Confirm validation retains name, connection, options, team selection and the nested create action; correct the prompt and retry.
  4. Confirm the redirect to the team with creation notice. Reopen the new judge and verify settings, requester ownership and a distinct ID; the source is unchanged.
- **Expected:** Only judge configuration is copied. The original's key and connection, account privileges/tokens, book assignments and judgements are not copied; saving uses the existing create contract.
- **Edge cases:** Inaccessible teams/private judges and sources outside the specified team return 404. Uncheck the team before Save to make the clone private.

### 12.12 Limit an AI judge to the scales it can predict

A judge whose model only predicts certain labels (for example a classifier trained on 0–3) can list the scales it supports in **Limit to scales**, one per line. Blank means any scale. The match is exact: a 0–3 judge can't fill a 0/1 or 0–4 book.

- [ ] **Steps:**
  1. Edit an OpenAI judge, open it without a book, and type `0,1,2,3` in **Limit to scales** (don't save yet). In **Test & Refine**, open **Rating scale to test with**.
  2. Pick a 0/1 scale, then the 0–3 scale.
  3. Type `abc` in **Limit to scales** and Save; then set it back to `0,1,2,3` and Save.
  4. Open the **Settings** of a book on a 0/1 scale that doesn't have this judge yet, and of one on 0–3.
  5. On the 0–3 book, assign the judge and turn on **Auto-run on new pairs**; save. Then change the judge's limit to `0,1` and add a query/doc pair to that book.
  6. Make another judge wake this one when unsure (on the judge's page), and open the 0/1 book's **Settings** with that other judge assigned.
- **Expected:**
  - Step 1: the picker splits into **Supported scales** and **Unsupported scales** groups as you type; with nothing that fits, it says "None of your scorers uses a scale this judge is limited to."
  - Step 2: picking 0/1 keeps the typed limit, shows "Rating scale added to the prompt — from …", disables **Run Prompt** and shows "This judge can't rate on this scale (see Limit to scales above)". Picking 0–3 re-enables it.
  - Step 3: `abc` is refused with "Limit to scales must be whole numbers separated by commas, one scale per line (e.g. 0,1,2,3)"; the valid limit saves.
  - Step 4: on the 0/1 book the judge's checkbox is disabled with an "Incompatible with this book's scale (0,1)" badge; on the 0–3 book it reads "only rates on scale 0,1,2,3".
  - Step 5: the book page shows the judge's ▶ disabled with "Can't run: it can't rate this book's scale (0,1,2,3)" on hover, and adding the pair queues no judging for it.
  - Step 6: the other judge's line reads "wakes {judge} when unsure", followed by "but {judge} won't be woken here: it can't rate this book's scale (0,1)".
- **Edge cases:**
  - [ ] Select the incompatible judge anyway (e.g. by editing the form's HTML) and save the book: it isn't assigned, and the page says "Not assigned: {judge} can't rate on this book's scale (0,1)." If the save also fails (blank book name), that note shows once, not again on the next page.
  - [ ] On a book that already has judgements, pick a scorer with a different scale together with a judge that only fits the new scale: the scale change is refused, and the judge isn't assigned.
  - [ ] Request a run of the incompatible judge directly (`PATCH /books/:id/run_judge_judy/:judge_id`): it is refused with "AI Judge {name} can't run: it can't rate this book's scale (…)".
  - [ ] Limit a judge while a run of it is queued: the run stops before judging, and the book page says "Judging by {judge} stopped: it can't rate this book's scale (…)", not "completed".

### 12.13 Open the New calibration dialog

A calibration runs an AI judge on a random sample of pairs another judge has rated and compares the two (`docs/todo/judge_calibration.md`). Only the page and its dialog exist so far: **Start** stays disabled until running a calibration is built.

- [ ] **Steps:**
  1. Open a book that has human judgements (Book of Ratings) and click the **Judge Calibration** tab, next to Overview and Judge Overview.
  2. Click **New calibration**. Choose an AI judge, then a human under **Compare against**.
  3. Set **Sample size** to `12`, then to more than the reference rated, then back to `50`.
  4. Choose an AI judge with fewer than 30 rated pairs under **Compare against**; then choose the same judge in both lists.
  5. Close the dialog, go to the book overview, and click the ◎ **Calibrate** icon on an AI judge's row in Judge Activity, including an on-call judge.
- **Expected:**
  - The page explains calibration (**What it's for**, **How to use it**, **What you get**, and a **Good to know** note), shows "No calibrations on this book yet.", and the **Judge Calibration** tab is active, with no Overview sub-navigation under it.
  - **Compare against** lists every judge with usable ratings on the book's scale, marked AI or human, with its pair count. Unrateable, judge-later, off-scale and anonymous ratings aren't counted.
  - Once both judges are chosen: "{n} pairs rated by {reference} on the book's scale.", "Between 30 and {n} pairs." (500 at most), and "This makes {size} calls to {judge}." Choosing a reference with fewer pairs than the sample size lowers the sample size to match.
  - A size outside the range shows "Pick a sample size between 30 and {n}." and no call count; the field keeps what was typed.
  - A reference under 30 pairs shows "{reference} has rated only {n} pairs on this book's scale; a calibration needs at least 30."; the same judge in both shows "A judge can't be calibrated against itself."
  - The shortcut opens the Calibration page with the dialog already open and that judge chosen.
  - **Start** is enabled only once both judges are chosen and nothing is wrong. **Same pairs as an earlier calibration** is disabled until the book has a calibration.

### 12.14 Run a calibration and read the result

- [ ] **Steps:**
  1. On Book of Ratings, open **Judge Calibration** → **New calibration**. Calibrate a TypeSafe Jev judge against a human, 50 pairs, and **Start**.
  2. Watch the run's page while it runs, without reloading.
  3. When it's done, click a number in the grade-by-grade table, then open **unrateable answers**.
  4. Click **Tune and run again…**: for the Jev judge lower **Minimum confidence** (e.g. 0.5); for a chat judge (OpenAI) edit the **Prompt**. Start it. While it runs, click **Cancel**, then **Resume**.
  5. On the new run's page, open **Prompt this run used**, and read **{judge}'s runs on these pairs**. Click **Apply these settings to {judge}**, then open the judge's edit page.
  6. Edit the judge's prompt, open the first run again, then go back to **Judge Calibration**.
  7. Start a calibration with **Same pairs as an earlier calibration**.
  8. Start a **New calibration** sampled by **Queries**, 20 of them, against a reference that rated whole top lists (OSC Team Member on Book of Ratings). Then choose a reference that rated only scattered pairs.
  9. On the result, open **Ranks agreement**; then open a pair-sampled run's **Ranks agreement**.
- **Expected:**
  - Only the **Judge Calibration** tab is selected (marked β for beta), and the Overview sub-navigation isn't shown. **What is calibration, and how do I use it?** expands the explanation, on the list and on a run's page. The header says what the judge was measured with (model, and minimum confidence for Jev).
  - The progress bar counts up live, and the results replace it when the run finishes, still on the run's page.
  - The headline gives α (or "Not enough pairs compared" with why, when fewer than 30 rateable answers came back), same grade, within one grade, compared and unrateable counts, and which way the judge leans. Clicking a cell lists exactly its pairs, with the judge's explanations.
  - **Run again** makes a new run on the same pairs with what was entered, without changing the judge: its header says what it was measured with, its page says its settings aren't the judge's saved ones (naming what differs), and **{judge}'s runs on these pairs** lists that judge's runs on the same pairs (not other judges') with their settings and figures, and what changed between them. Cancel stops a run and Resume answers only the pairs it hadn't. **Apply** asks first, then the judge's edit page shows the run's prompt and minimum confidence.
  - After the prompt edit, the first run is marked stale on its page and on the list.
  - The dialog lists each reference's full queries, offers **Queries** with "up to {queries × 10} calls", and for a reference with fewer than 10 full queries disables it and says why, falling back to pairs.
  - A query sample reads "20 queries (200 pairs)" on the list and the run's header. **Ranks agreement** shows Kendall's τ (or why not, under 10 compared queries), the average score shift, the queries moving by 0.1 or more, how many queries were left out for an unrateable answer, the lean, and a per-query table with nDCG@10 for both judges, largest shift first. A pair sample's **Ranks agreement** explains that it needs a sample drawn by queries.
  - A page left open while a run finishes ends on **Done** with **Tune and run again…**, without a reload.
  - No judgement, rating or Judge Activity count changes at any point.
