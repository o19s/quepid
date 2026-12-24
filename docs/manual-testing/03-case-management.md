# Part 3: Case Management

## Overview

The Cases list page (`/cases`) is where you find, filter, create, import, archive, and share Cases — the top-level container for a relevance-tuning effort. Once you open a specific case, you're in the Core Workbench (Parts 4–6).

## Test scenarios

### 3.1 Cases list — browsing and filtering

- [ ] **Steps:**
  1. Log in and go to `/cases`.
  2. Confirm the table shows: ID, Case Title (link), Last Try #, # of Queries, Last Score (or "Never Run", with a 🐸 titled "Hop to it! There are unrated results!" when the latest run left results unrated), Last Run On (relative, e.g. "2 hours ago", with the full date on hover), Last Run By, Associated Judgements (badge count or "—"), Teams (linked), Owner.
  3. Type a partial case name into the filter box, submit.
  4. Type an exact case ID into the filter box, submit.
  5. Use the **Team** dropdown to filter to a specific team's cases; set back to "All".
  6. Use the **Mine | Shared with me** toggle buttons: **Mine** lists only cases you own; **Shared with me** lists cases you see through a team but don't own (including cases whose owner is gone). With neither (or both) toggled, every case is listed.
  7. Check the **Archived** checkbox — list should auto-submit and switch to archived cases only. Uncheck to return to active cases.
- **Expected:** Each filter narrows the list correctly; filters can combine (e.g., owner + team + text + archived together).
- **Edge cases:**
  - [ ] Filter text that matches nothing — table should render empty, not error.
  - [ ] With zero cases at all (no filter applied), confirm the "Create your first case by clicking New Case above." message appears — and confirm it does **not** appear when a filter/search/owner/team/archived selection simply matches zero cases (i.e. you still have cases overall, just none matching).
  - [ ] For a case with a long score history, confirm Last Score, Last Run On, and Last Run By match its latest run. Cases without scores still show "Never Run"; a score without a user shows "System". The list should fetch only one score summary per visible case, without loading historical query payloads.
  - [ ] Pagination — with enough cases to span multiple pages, confirm page controls work and filters persist across pages.
  - [ ] Confirm only cases you're "involved with" (own, or shared via a team you belong to) ever appear — log in as a second unrelated account and confirm you don't see the first account's private cases.

### 3.2 Create a new case: launch, Welcome and Name

The wizard's later steps are 3.2c (Endpoint), 3.2d (Display Fields and Queries) and 3.2e (Finish, landing and the product tour).

- [ ] **Steps:**
  1. Click **Relevancy Cases > Create a case** in the top navbar dropdown (there's no standalone "New Case" button on the `/cases` list page itself), or the equivalent button inside an existing case's workbench.
  2. A wizard modal opens automatically. As in the Angular wizard it has no title bar or Cancel footer: each step shows its own heading, an × in the corner asks to abandon the case, and the steps are dots along the bottom (green done, dark grey current), where a completed step's dot goes back to it. Step through: **Welcome** → **Name** (starts blank; enter a case name).
- **Expected:** The wizard opens on Welcome and continues to the Endpoint step once a case name is entered.
- **Edge cases:**
  - [ ] Leave the case name blank and try to proceed — should be blocked.
  - [ ] Press Enter in the case name to continue.
  - [ ] Visit `/cases/new` directly (no query param needed — it always creates a brand-new case immediately and redirects to `/case/:id/try/1?showWizard=true`) — confirm the wizard auto-triggers. Note: reloading that redirected URL re-triggers the wizard again each time, since `showWizard=true` stays in the URL and is never stripped client-side (`app/javascript/controllers/wizard_launcher_controller.js`) — this is current behavior, not a one-time trigger.

### 3.2b Case wizard: Static CSV endpoint

- [ ] **Steps:**
  1. Start the wizard (3.2) and choose the **Static** engine on the Endpoint step.
  2. Select a CSV with headers `Query Text`, `Doc ID`, `Doc Position` (extra columns allowed).
  3. Complete the wizard.
- **Expected:** The Endpoint step shows the static explanation and a collapsible Static Dataset guide with a sample CSV instead of the URL fields, and Continue stays disabled until a CSV is imported. Choosing a file shows it under a "CSV" heading, with any header or format error above it in red; nothing is imported until **Import** (which then stays disabled). A successful import says "Static data imported successfully." below the file, not in the wizard's error alert; a snapshot-backed search URL is generated, the Display Fields step starts with Title blank (ID `id`) and requires a title before continuing, the queries from the CSV are pre-filled on the Queries step, and the finished case shows the static queries with results in CSV order.
- **Edge cases:**
  - [ ] CSV missing one of the required headers — clear validation error, cannot continue.
  - [ ] Header names and values with leading/trailing whitespace — trimmed before validation and import.
  - [ ] Blank lines between records or at the end — ignored; nonempty malformed rows still rejected.
  - [ ] Rows with too few/many columns or unclosed quoted fields — CSV format error; no import request is sent.
  - [ ] Quoted commas, escaped quotes, and line breaks — preserved as field content.
  - [ ] Non-CSV file chosen — rejected with a message.
  - [ ] Confirm Add Query is disabled on the resulting case (4.2 edge case) and the Query tab shows the static-engine message (4.10).

  - [ ] Omit `Snapshot Time` from the static CSV; the import retains the server-generated snapshot timestamp. Snapshot-import metadata headers with spaces are rejected as document field names.

### 3.2c Case wizard: Endpoint step

- [ ] **Steps:**
  1. Open the wizard as in 3.2 and continue past **Name**.
  2. On **Endpoint** (two accordion panels, both closed on arrival: **Create a new Search Endpoint** or **Use an existing Search Endpoint** (searchable Tom Select choices with engine icons); opening one closes the other, and opening Create drops a chosen existing endpoint. In Create, choose a search engine by its logo tile — Solr / Elasticsearch / OpenSearch / Vectara / Algolia / mapper-based engines such as Vespa and Qdrant / Static File / Search API — enter the endpoint URL, choose Proxy vs. CORS as appropriate, optionally use "ping it" to validate without leaving the step, and click **Continue** to validate).
- **Expected:** A reachable endpoint continues to Display Fields; failures stay on the step with that engine's troubleshooting.
- **Edge cases:**
  - [ ] Existing endpoint choices exclude Static File endpoints without showing the old sharability warning.
  - [ ] Enter an invalid/unreachable endpoint URL and use "ping it", then **Continue** — both stay on the Endpoint step and show the error plus that engine's troubleshooting: for Solr, the proxy quick fix (only while not proxying), a direct link to the URL with an external-link arrow icon, the `queryresponsewriter` curl command (including any basic-auth credential), and the troubleshooting wiki link; for Elasticsearch/OpenSearch, the proxy and CORS advice and the POST question. **Skip Validation** appears only after a connection failure (not after a mapper error).
  - [ ] Choose the generic **Search API** engine — "Custom Mapper Required" appears and Continue is unavailable; **Use Mapper Wizard** deletes the draft case and opens the Mapper Wizard.
  - [ ] Custom Headers: the None / API Key / Custom selector fills a starting template and the editor is read-only on None; choosing an existing endpoint that has headers shows them as Custom.
  - [ ] Check each engine's per-engine hints: the URL-format tip, Basic Authentication hidden for Vectara/Algolia, and the "Static File endpoints are NOT sharable" note when the account has static endpoints.
  - [ ] The API method select (JSONP / GET) appears only for Solr, inside the collapsed **Solr Configuration** section, and not at all when the instance requires proxying. Custom Headers, Basic Authentication and the proxy option sit in the collapsed **Advanced** section; other engines, including an existing mapper endpoint stored as `AUTO`, keep their method.
  - [ ] Choose an existing Search API endpoint whose mapper throws on the response, defines no `numberOfResultsMapper` or `docsMapper`, or is not valid JavaScript — **Continue** stays on the Endpoint step with a mapper message and no **Skip Validation**. With a working mapper the fields found in the response appear as Title/ID suggestions.
  - [ ] Choose an existing Search API endpoint: the Endpoint step asks only for a test query ("You'll configure the query pattern in a later step."). On the Query step, a **Query Pattern** box shows the endpoint URL and method and is seeded with the endpoint's test query (a one-line input for GET, a textarea otherwise); it warns until it contains `#$query##`, and when cleared shows "Query pattern is required." with Continue disabled.
  - [ ] Choose an existing Search API endpoint with no saved test query — "Test query is required to validate the endpoint." shows and Continue stays disabled until one is entered; **ping it** stays available.
  - [ ] Enter an HTTPS Quepid session pointed at an HTTP-only Solr endpoint — confirm the wizard surfaces the protocol-mismatch guidance (see also `core-overrides.css`/HTTPS notes for Solr JSONP in the project's engineering docs).
  - [ ] Hit the protocol mismatch from a mapper-based tile (Vespa, Qdrant) and follow the reload link — the wizard reopens on the same tile, and before **Finish** the try's endpoint is a Search API endpoint carrying that preset and its mapper (it is not detached, and its engine is not the preset id). With `REQUIRE_PROXY_FOR_ALL_SEARCH_ENDPOINTS=true` the reload's endpoint fails validation, so the try keeps its previous endpoint instead of losing it (Legacy saved the try with no endpoint).
  - [ ] Choose Vespa with POST and a validation query such as `yql=select * from sources * where true&ranking.profile=bm25`; confirm validation sends separate named parameters and advances to Fields. Bare YQL and JSON request bodies should also validate.

### 3.2d Case wizard: Display Fields and Queries

- [ ] **Steps:**
  1. Open the wizard and complete Name and Endpoint (3.2, 3.2c).
  2. On **Display Fields**, choose Title and ID (required) and any optional additional fields in the searchable multi-select.
  3. On **Queries**, add one or more queries; each row is removable.
- **Expected:** The chosen fields and queries carry through to Finish.
- **Edge cases:**
  - [ ] On Display Fields, Title and ID use searchable Tom Select dropdowns: select a suggestion with the keyboard and confirm both values survive going back and forward. Type and add an undiscovered field (including a nested path such as `author.name`); confirm it remains selected and the custom Title/ID typo confirmation applies before continuing.
  - [ ] On Display Fields, the Title/ID inputs suggest discovered fields, and typing part of an additional field (optionally with `thumb:`) narrows the suggestions; clicking one adds a removable selection inside the multi-select. Confirm selected fields are not offered again, custom names can be typed and added, and removing a selection updates the saved fields. A Title or ID that validation did not discover asks "could be a typo" before continuing (not for Search API engines, whose fields come from the mapper); cancelling stays on the step.
  - [ ] Press Enter in the Queries step's query input to add the query (staying on the step).

### 3.2e Case wizard: Finish, landing and product tour

- [ ] **Steps:**
  1. Complete the earlier steps (3.2 to 3.2d).
  2. On **Finish** ("That's It!"), complete the wizard.
- **Expected:** A new case is created and you land in its Core Workbench (Part 4), on its first try, connected to the chosen search endpoint.
- **Edge cases:**
  - [ ] Delay the query save after **Finish** — the wizard stays open with Finish disabled until settings, queries and onboarding status are saved. Force a query-save failure, then retry; the error stays in the wizard and navigation occurs only after success. Confirm a first-time tour starts on the loaded workspace and does not restart on reload; returning users receive no automatic tour.
  - [ ] Complete the wizard on an account whose `completed_case_wizard` flag is still `false` (the actual trigger — not tied to case count or account age; the flag only flips true once a wizard run is finished via **Finish**, so cancelling/dismissing earlier wizard runs leaves it eligible again) — confirm the product tour auto-starts shortly after the wizard completes.
  - [ ] In the walkthrough, confirm the background uses gentle 20% shading and arrows touch target edges without overlapping them. Check Case Header, Case Score, and Add Query on desktop and narrow layouts; Exit/Close ends the tour.

### 3.3 Import a case from JSON

- [ ] **Steps:**
  1. From `/cases`, click **Import Case from JSON**.
  2. Read the modal's explanation (best template is a previously exported case — see Part 6, Export).
  3. Choose a valid exported-case JSON file, click **Import**.
- **Expected:** A brand-new case is created from the file; spinner shows while processing; success navigates you to (or notifies you of) the new case.
- **Edge cases:**
  - [ ] Upload a non-JSON file, or JSON that doesn't validate as a proper case structure — should show a clear inline error in the modal (not a blank failure).
  - [ ] Upload a very large export — confirm reasonable behavior (progress indicator, no browser freeze).
  - [ ] Cancel mid-way through selecting a file — no partial case should be created.

### 3.4 Import snapshots from CSV

- [ ] **Steps:**
  1. From `/cases`, click **Import Snapshots from CSV**.
  2. Read the header requirement: `Snapshot Name,Snapshot Time,Case ID,Query Text,Doc ID,Doc Position`. Note the `Case ID` must already exist in Quepid.
  3. Prepare a CSV matching an existing case's ID (see the modal's sample data for format), upload it.
  4. Confirm the CSV preview panel shows before submitting.
  5. Click **Import**.
- **Expected:** Snapshot(s) get created against the referenced case, one snapshot per distinct `Snapshot Name`, viewable from that case's Compare Snapshots / History tools (Part 5).
- **Edge cases:**
  - [ ] Reference a `Case ID` that doesn't exist — should show a clear error, not silently create an orphaned snapshot.
  - [ ] Upload a CSV missing/misnamed headers — should be rejected with a clear message.
  - [ ] Upload a CSV with two different `Snapshot Name` values — confirm two separate snapshots are created correctly split by name.
  - [ ] Try submitting with no file chosen — the Import button should stay disabled until a file is selected (button starts `disabled`).
  - [ ] Round trip: export a snapshot from a case (**Export** → snapshot) whose queries include a comma (`shoes, red`) and a quoted phrase (`"star wars"`), then import that file here. Every row should import, and in Compare Snapshots each query's docs should line up with the case's existing query — no new `shoes` / `star wars` query should appear. (8.6.0 silently dropped rows containing commas.)
  - [ ] Pre-8.7 export: against a case that already has the query `"star wars"` (with quotes), upload a hand-written CSV with the required header and a row whose `Query Text` cell is `""star wars""`, with no outer quotes (e.g. `Legacy,2026-09-28T12:00:00Z,<case id>,""star wars"",<doc id>,1`). The query should keep its quotes, and in Compare Snapshots the doc should line up with the existing `"star wars"` query — no new `star wars` query should appear.
  - [ ] Upload a CSV with one malformed row (e.g. an extra unquoted comma in one line) — it should be refused with `CSV format error: line N: expected 6 columns but found 7.`, and nothing imported.

  - [ ] Import `Snapshot Time` as ISO 8601 or `MM/DD/YY HH:MM` (20YY), reload and confirm the exact calendar date. Invalid dates identify the CSV row before an import request is sent.

### 3.5 Archive / unarchive a case from the list

- [ ] **Steps:**
  1. On an active case's row, click the folder/archive icon in the rightmost column.
  2. Confirm the inline confirmation dialog ("Archive {case name}?" followed by the "deep freeze" explanation that the case can be found again through the **Archived** checkbox).
  3. Confirm — case should disappear from the active list.
  4. Check the **Archived** filter checkbox, find the case, click its (now green) unarchive icon, confirm the dialog, confirm.
- **Expected:** Archiving moves the case out of the default list and flashes "Case #{name} archived."; unarchiving reverses this and flashes "Case #{name} unarchived." Archiving also reassigns case ownership to the archiving user.
- **Edge cases:**
  - [ ] Archive a case you only have team access to (not owned) — confirm this is allowed if you have permission, and observe that ownership transfers to you.
  - [ ] Attempt to archive/unarchive a case ID that no longer exists (e.g., two tabs, one deletes while the other archives) — should flash "Case not found." rather than error.

### 3.6 Share a case from the list

- [ ] **Steps:**
  1. Click the share icon on a case row.
  2. In the modal, select a team from "Select a team to share this case with", click **Share with team**.
  3. Confirm the team now appears under "Already shared with".
  4. Click the team under "Already shared with" to unshare, confirm.
- **Expected:** Sharing/unsharing updates immediately and the case's Teams column on the list updates on reload. Flash messages confirm each action; repeating an already-done action produces an informational alert instead of a duplicate/error.
- **Edge cases:**
  - [ ] Share with a team you don't belong to — shouldn't be possible (the dropdown should only list your own teams).
  - [ ] Try sharing a case you don't have access to (e.g., via a stale/tampered request) — should be blocked with "You do not have access to that case."

> Case-level actions reachable from *inside* a case (Clone, Delete/Archive/Delete-all-queries, Export, Judgements linkage) are covered in Part 6, since they live in the Core Workbench toolbar, not this list page.
