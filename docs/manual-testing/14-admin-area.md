# Part 14: Admin Area

## Overview

The Admin area (`/admin`) is gated to users with `administrator? == true`. There's no self-service path to become an admin — an existing admin must promote another user via Admin > Users > Edit. Non-admins should never see the "Admin Home" nav link at all.

Use the `quepid+admin@o19s.com` seed account (Part 1) to test this part.

## Test scenarios

### 14.1 Admin access gating

- [ ] **Steps:**
  1. Log in as a non-admin user. Confirm no "Admin Home" nav link appears anywhere in the UI.
  2. Attempt to navigate directly to `/admin`.
- **Expected:** Redirected to the home page with an alert like "You must be a Quepid Administrator." below the navbar in the page flow.
- **Edge cases:**
  - [ ] Repeat for each admin sub-page directly by URL (`/admin/users`, `/admin/announcements`, `/admin/search_engines`, `/admin/websocket_tester`, `/admin/proxy_allowlist_entries`) — confirm all are equally gated, not just the index.

### 14.2 Admin Home dashboard

- [ ] **Steps:** Log in as an admin, go to `/admin`. Confirm three cards: **Managing Quepid** (Users, Announcements), **Analytics** (SQL Analytics), **Background Jobs & Performance Monitoring** (Job Manager, Websocket Tester, Rails Pulse).
- **Expected:** All links navigate to their respective tools without error.

### 14.3 User management — list & search

- [ ] **Steps:**
  1. Go to Admin > Users. Confirm columns: Username/Name/Signed Up/Marketing/# Logins/Administrator?, with a lock icon shown inline for locked users.
  2. Use "Filter by email or name".
  3. Try **Export** (CSV) and **Export JSON**.
- **Expected:** Filters and both export formats work and reflect the current filtered set (verify whether export respects the active filter or always exports everything — worth confirming either way).

### 14.4 User show page & Pulse activity

- [ ] **Steps:**
  1. Open a user with a reasonable amount of activity (e.g., `realisticActivity`).
  2. Confirm displayed fields: Email, Name, Company, Signed Up (+ time ago), Created by Invite?, Email Marketing, Number of Logins, Is Administrator?, Locked?. Confirm the password hash is **not** displayed.
  3. Review the **Pulse** charts: Cases viewed, Cases scored, Cases created, Queries created, Books created, Judgements created.
  4. Open a **pending-invite** user who hasn't accepted yet.
- **Expected:** Pulse charts render grouped-by-date counts for a normal user. For a pending-invite user, confirm the info alert "This user hasn't accepted the invite to join Quepid, therefore no usage data is available." replaces the charts.

### 14.5 Lock / unlock a user

- [ ] **Steps:**
  1. On a test user's show page, click **Lock**, confirm the lock icon now appears next to their email in the Users index.
  2. In a separate session, attempt to log in as that user — confirm login is blocked.
  3. Return to Admin, click **Unlock**.
  4. Confirm the previously-blocked user can now log in again.
- **Expected:** Lock immediately prevents login; unlock immediately restores it.
- **Edge cases:**
  - [ ] Lock a user who is **currently logged in** in another tab — confirm whether their active session is invalidated immediately or only on their next login attempt (record actual behavior either way, since this affects security expectations).
  - [ ] Lock/unlock yourself (the admin account) — confirm this doesn't lock you out of your own admin session unexpectedly.

### 14.6 Edit a user

- [ ] **Steps:**
  1. Open a test user's **Edit** page.
  2. Toggle "Quepid Administrator?" on for a second test account, save; log in as that account and confirm admin access now works.
  3. Toggle it back off, confirm admin access is revoked.
  4. Set a plain-text password/confirmation for a user, save, confirm they can log in with it.
- **Expected:** Admin flag and password changes take effect correctly. A successful save shows one green footer notice "User was successfully updated."; invalid input shows validation errors without a saved notice.
- **Edge cases:**
  - [ ] Toggle "Quepid Administrator?" off on the account you're **currently logged in as** — confirm the resulting behavior (should not silently break your own active session in a confusing way).

### 14.7 Assign judgements to anonymous user (admin-level)

- [ ] **Steps:**
  1. On a user's Edit page, note the count of judgements owned by them.
  2. Click **Assign Judgements to Anonymous User**.
- **Expected:** That user's `Judgement` rows have their `user_id` nilled out (reassigned to anonymous); the page text explains this is a prerequisite step before deleting a user who owns judgements.

### 14.8 Delete a user

⚠️ Use a disposable test account.

- [ ] **Steps:**
  1. On a disposable test user's Edit page, click **Delete this User**.
  2. Confirm the dialog reads "Are you sure you want to delete this User?" (previously a copy-paste bug read "this Search Endpoint" — fixed).
  3. Confirm the deletion.
- **Expected:** The user is deleted.
- **Edge cases:**
  - [ ] Attempt to delete a user who still owns un-reassigned judgements (skip step 14.7 first) — confirm it's blocked gracefully (re-renders the Edit page with an error) rather than crashing, since `User#judgements` uses `dependent: :restrict_with_error`.
  - [ ] Delete a user who owns cases/teams — confirm downstream effects match what you'd expect from Part 1.9 (account self-deletion) applied via the admin path: owned cases/books are nullified (not deleted) if shared with a team, and survive.
  - [ ] Try deleting a user who authored an **Annotation** (Part 5.4) — confirm the Edit page shows an annotations restriction error with HTTP 422. The user, annotations and linked score history survive, ownership remains unchanged, and no foreign-key error page appears. The same restriction applies to self-service deletion (Part 1.9).

### 14.9 Announcements

- [ ] **Steps:**
  1. Go to Admin > Announcements, click **New**.
  2. Enter announcement text (try including basic HTML/an emoji, per the help text "You can use HTML and emojis").
  3. Save, then click **Turn Off**/**Make Live** to publish it.
  4. Log in as a **different**, non-admin user and confirm the announcement banner appears at the top of their page.
  5. Dismiss/see the banner, then reload — confirm it does **not** reappear for that same user (seen-once behavior).
  6. Back in Admin, confirm the "Views" column incremented.
  7. Publish a second announcement live at the same time as the first — confirm which one (if not both) actually shows to end users.
- **Expected:** Successful creates and updates show green notices "Announcement was successfully created." and "Announcement was successfully updated."; invalid input does not show a saved notice. Only live (published) announcements show; each user sees a given announcement at most once; view counts track correctly.
- **Edge cases:**
  - [ ] Enter a `<script>` tag or other active HTML in the announcement text — since this renders as raw HTML (`html_safe`) to every user, confirm your organization's risk tolerance here is understood; this is a legitimate XSS-shaped surface if announcement authorship isn't fully trusted. Flag to the team if this feels like it needs tightening.
  - [ ] Enter very long announcement text — confirm the banner wraps sensibly rather than breaking page layout.
  - [ ] Delete an announcement (Edit page, browser confirm dialog) — confirm it disappears from the index and stops showing to users.

### 14.10 Websocket Tester

- [ ] **Steps:**
  1. Go to Admin > Websocket Tester.
  2. Review the dumped ActionCable config (per-environment settings) shown for diagnostics.
  3. Click **Run Test Background Job**.
  4. Watch the notification area for a live countdown that updates once per second.
- **Expected:** Flash notice confirms the job was queued ("Websocket Tester Background Job was queued up." — previously a typo read "Websocker", fixed). The live countdown should then appear via ActionCable/websocket push.
- **Edge cases:**
  - [ ] If the countdown never appears, this indicates an ActionCable/Redis/adapter misconfiguration in this environment — that's exactly what this page exists to surface, so treat a missing countdown as an infrastructure bug to report, not a UI bug.

### 14.11 Mounted engines (Job Manager, SQL Analytics, Rails Pulse)

- [ ] **Steps:**
  1. As an admin, open **Job Manager** (MissionControl::Jobs) from the Admin Home — confirm it loads and shows background job queues/status.
  2. Open **SQL Analytics** (Blazer) — confirm it loads and can run a basic query.
  3. Open **Rails Pulse** — confirm its setup screen or dashboard loads.
  4. As a **non-admin**, attempt to reach all three directly by URL (`/admin/jobs`, `/admin/blazer`, `/admin/rails_pulse`) — confirm access is denied with 404 responses. Repeat Rails Pulse without signing in and at `/admin/rails_pulse/requests`.
- **Expected:** All three tools are reachable only by admins. Rails Pulse follows upstream's authentication defaults: the route gates all environments, with an additional engine authorization predicate outside development/test.

### 14.12 Create a user (admin)

- [ ] **Steps:**
  1. Go to Admin > Users > **New User** (`/admin/users/new`).
  2. Fill Email, Name, Company, a plain-text Password and confirmation, optionally tick Administrator, and save.
  3. Repeat, but supply a pre-encrypted password hash (the **Encrypted Password** field) instead of a plain password.
  4. Log in as each new user.
- **Expected:** Redirects to the new user's Admin show page with the green notice "User was successfully created.". The plain-password user logs in with that password; the pre-encrypted user logs in with the password the hash represents (the hash is stored as-is, not re-encrypted). The Administrator flag grants `/admin` access.
- **Edge cases:**
  - [ ] Duplicate email or blank email — form re-renders with validation errors, no user created.
  - [ ] Password/confirmation mismatch — validation error.
  - [ ] Delete the test users afterward (Part 14.8) so seed data stays clean.

### 14.13 Rails Pulse monitoring

- [ ] **Steps:**
  1. Visit ordinary Quepid pages, then open Admin > Rails Pulse as an administrator.
  2. If the setup screen says summaries are pending, wait for the hourly summary or run `rails runner 'RailsPulse::SummaryJob.perform_now(Time.current.beginning_of_hour)'` in the existing server container.
  3. Confirm dashboard charts render. Open Requests and inspect a request's duration, response status, normalized SQL and operation timeline.
  4. Run the Websocket Tester job (14.10), then open Pulse's Jobs page and inspect its completion status and duration.
- **Expected:** Requests and background jobs are recorded without changing their behavior. Pulse's own dashboard requests are excluded. Raw SQL and job arguments remain uncaptured, matching upstream; summary and cleanup jobs run on the upstream hourly/daily schedules.
- **Edge cases:**
  - [ ] Verify a failed job remains failed and appears in monitoring.
  - [ ] Verify cleanup removes expired monitoring data while retaining recent data in an isolated database.

### 14.14 Proxy allowlist entries

Requires `PROXY_ALLOWLIST_ADMIN_MANAGED=true` (on in the dev `docker-compose.yml`). See DEVELOPER_GUIDE.md "Proxying to internal search engines".

- [ ] **Steps:**
  1. As an admin, open Admin > **Proxy Allowlist** in the sidebar. Confirm the warning that entries apply to every logged-in user's proxy requests, and the Proxy Allowlist Entries section.
  2. Click **New Allowlist Entry**, choose Network, enter `10.0.5.0/24` with a note, and create.
  3. Edit the entry: change the value to `10.0.6.0/24` and the note, and save. If possible, do this as a second admin.
  4. Delete the entry, accepting the confirmation.
- **Expected:** After create, the entry is listed with its kind, value, note, and the admin's email and time under both Added and Last changed. The edit form shows the kind read-only; after saving, the new value and note are shown and Last changed names the editing admin. After delete, the entry is gone. The Rails log has one `[proxy_allowlist]` line per create, update (old → new value) and delete, naming the admin.
- **Edge cases:**
  - [ ] Invalid and too-broad values are rejected with a validation message and nothing saved, both on add and on edit: `10.0.0.0/8` (broader than /16), `127.0.0.1`, `0.0.0.0/16` and `169.254.169.254` (loopback/unspecified/link-local), `10.0.0.0/99` (invalid), host `*.internal` (wildcard), and a duplicate of an existing entry. On edit, the stored value is unchanged.
  - [ ] Set `PROXY_ALLOWLIST_ADMIN_MANAGED=false` in `.env` and recreate the app container (a plain restart keeps the old environment): no sidebar link, and `/admin/proxy_allowlist_entries` returns 404.
  - [ ] As a non-admin, `/admin/proxy_allowlist_entries` redirects with "You must be a Quepid Administrator." (14.1).

### 14.15 Search engine switches

- [ ] **Steps:**
  1. As an admin, open Admin > **Search Engines** in the sidebar. Confirm one switch per engine: Solr, Elasticsearch, OpenSearch, Vectara, Algolia, Static File, Search API, Vespa, Qdrant and PostgreSQL search.
  2. Turn **Solr** off: Cancel the confirmation once, then Confirm it. Turn **Qdrant** off and **PostgreSQL search** on.
  3. Open the case wizard and, on Endpoint, **Create a new Search Endpoint**.
  4. Open **New Search Endpoint** from Search Endpoints, then edit an existing Solr endpoint.
  5. Turn **Search API** off and reload the Search Endpoints list.
  6. Restore the switches.
- **Expected:** Turning an engine off or on asks for confirmation; Cancel leaves the switch as it was. Each change saves at once, shows what changed, such as "Solr turned off.", and survives a reload, with no restart. The wizard shows only the engines that are on and preselects the first of them. The endpoint form's Search engine list leaves out engines that are off, except the one the edited endpoint already uses. With Search API off, the button for a new Mapper Wizard endpoint is gone. The Rails log has one `[app_settings]` line per change, naming the admin.
- **Edge cases:**
  - [ ] With an engine off (try Solr, Qdrant and PostgreSQL search), its endpoints are still listed, with a "Turned off" badge. A case on one opens, but its queries show "This search engine is turned off…" and Tune Relevance shows the same warning. Turning the engine back on and reloading the case restores the results.
  - [ ] With an engine off, choosing its existing endpoint in the wizard or Tune Relevance is refused with the same message, cloning it is refused, its edit form shows the badge, a background evaluation records it on every query, and stored snapshots still open.
  - [ ] With every engine off, the wizard and **New Search Endpoint** say so, and the wizard shows no URL field or Continue button for a new endpoint.
