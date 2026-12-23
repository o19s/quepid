import { expect, Page } from "@playwright/test"

/**
 * Shared navigation and screenshot helpers for the core case UI (`core` layout).
 * Used by core_smoke, core_pages, core_pages_narrow_viewport, modal_a11y, and popover_visibility.
 */
// The one case in the shared dev DB known to have a working search endpoint, existing queries,
// and a last score — the single source of truth for every spec that needs "a case with real
// data" (this file's CASE_ID, plus SNAPSHOT_CASE_ID in snapshots_and_annotations.spec.ts and
// QUERIES_CASE_ID in dom_migration_screenshots.spec.ts, which both import this instead of
// hardcoding their own copy of the same number).
//
// "E2E Static Fixture (10s of Queries)" (case 219) is a clone of "10s of Queries" (LIVE_SOLR_CASE) —
// same 20 queries and ratings, but its try's search endpoint is Quepid's own `static` engine,
// pointing at a snapshot of its results (`/api/cases/219/snapshots/2/search`) instead of
// the real external `quepid-solr.dev.o19s.com` host "10s of Queries" uses.
// That external dependency was the root cause of most Playwright screenshot flakiness in this
// suite: JSONP round-trips to a shared, uncontrolled third-party-ish host, contended further
// whenever several specs (or several manual full-suite runs) hit it back-to-back, occasionally
// pushed total page-settle time past even generous waits, and its live results genuinely
// varied run to run (see dynamicRegions()'s scorable-content masks below, still needed for
// masking even on a static case, just no longer for genuine live-search variance). Static
// search has zero network dependency and always returns the same 20 queries' same captured
// top-10 docs — deterministic by construction, not by discipline.
//
// Case IDs here are just whatever the shared dev DB currently has at that row, not a fixed
// fixture in the Rails-test-suite sense — if this case or its snapshot/search-endpoint ever
// gets deleted, recreate it with `thor sample_data:e2e_fixture` (lib/tasks/sample_data.thor's
// RICH_CASE_FIXTURE_ID, the same 219 as below — rename one and rename the other to match) or by
// hand (clone a real case → take a snapshot with "Record Document Fields?" checked → create a
// `static` SearchEndpoint pointing at `/api/cases/:id/snapshots/:snapshot_id/search` → point the
// clone's try at it) rather than reverting to a live external engine. See DEVELOPER_GUIDE.md's
// Playwright E2E section.
export const RICH_CASE_FIXTURE_ID = 219

function readCaseId(): number {
  const raw = process.env.QUEPID_E2E_CASE_ID
  if (raw === undefined || raw === "") return RICH_CASE_FIXTURE_ID
  const n = Number(raw)
  if (!Number.isInteger(n) || n < 1) {
    throw new Error(`QUEPID_E2E_CASE_ID must be a positive integer; got ${JSON.stringify(raw)}`)
  }
  return n
}

export const CASE_ID = readCaseId()

// Seeded cases (lib/tasks/sample_data.thor) that specs open by name. Their ids shift whenever the
// seed adds a case (QDRANT CASE pushed 10s of Queries from 6 to 7), so look them up instead.
/** Live statedecoded Solr case with 20 queries and ratings, shared with OSC; can add queries. */
export const LIVE_SOLR_CASE = "10s of Queries"
/** The Qdrant case, which has an embedder. */
export const EMBEDDER_CASE = "QDRANT CASE"

const caseIdsByName = new Map<string, number>()

/** The id of the signed-in user's one case with this name (cached per worker). */
export async function caseIdByName(page: Page, name: string): Promise<number> {
  const cached = caseIdsByName.get(name)
  if (cached !== undefined) return cached
  const response = await page.request.get("api/cases", { headers: { Accept: "application/json" } })
  expect(response.ok(), `GET api/cases: ${response.status()}`).toBeTruthy()
  const { all_cases: cases } = (await response.json()) as {
    all_cases: { case_id: number; case_name: string }[]
  }
  const matches = cases.filter((kase) => kase.case_name === name)
  if (matches.length !== 1) {
    throw new Error(`Expected one case named ${JSON.stringify(name)}; found ${matches.length}`)
  }
  caseIdsByName.set(name, matches[0].case_id)
  return matches[0].case_id
}

export async function gotoCase(
  page: Page,
  query: string = "",
  caseId: number = CASE_ID
): Promise<void> {
  const suffix = query ? `?${query}` : ""
  await page.goto(`case/${caseId}${suffix}`)
  await page.waitForSelector(".results-list-element li, .modal.show", { timeout: 20_000 })
  // `.search-feedback` matches *two* elements (a "Bootstrapping Queries" div
  // and a separate "Updating Queries: X / Y" div, both toggled with `d-none`
  // by queries_list_controller.js) -- while
  // either is visible it occupies real layout space, so whether one happened
  // to still be up shifts everything below it, which no amount of
  // pixel-masking can fix (it's a layout difference, not a content one).
  // `page.waitForSelector(selector, {state: 'hidden'})` only tracks the
  // *first* matched element, so it resolved as soon as the (fast)
  // bootstrapping div hid even while the searching div was still up --
  // asserting the visible-locator count reaches 0 covers both. A live-Solr
  // case (e.g. "10s of Queries", still used deliberately by core_smoke.spec.ts's
  // explain-modal test) needs real headroom for 20 queries against a real
  // external host; the default static fixture settles almost immediately,
  // but the wait is harmless there too.
  await waitForSearchSettled(page)
}

/**
 * Waits until the Stimulus controller `identifier` is connected to the element matching
 * `selector`. Rails pages lazy-load their controllers (`lazyLoadControllersFrom`), so a
 * button can be visible and clickable before the controller that handles it has connected:
 * a Bootstrap modal opened that early never runs the controller's `show.bs.modal` action.
 */
export async function waitForStimulusController(
  page: Page,
  selector: string,
  identifier: string
): Promise<void> {
  await page.waitForFunction(
    ([sel, id]) => {
      const element = document.querySelector(sel)
      const app = (
        window as unknown as {
          Stimulus?: { getControllerForElementAndIdentifier(e: Element, i: string): unknown }
        }
      ).Stimulus
      return !!(element && app?.getControllerForElementAndIdentifier(element, id))
    },
    [selector, identifier] as const
  )
}

/**
 * Wait until both `.search-feedback` elements are hidden (queries finished
 * running). Fails rather than continuing on a timeout, so later steps never
 * race an unsettled page.
 */
export async function waitForSearchSettled(page: Page, timeout = 40_000): Promise<void> {
  await expect(
    page.locator(".search-feedback:visible"),
    "precondition: query searches should finish (.search-feedback hidden) before the test continues"
  ).toHaveCount(0, { timeout })
}

/** Expand the first query row unless results are already visible. */
export async function expandFirstQuery(page: Page): Promise<void> {
  if ((await page.locator("search-result").count()) > 0) return
  const toggle = page
    .locator('.results-list-element li .toggleSign[data-action="click->query-row#toggle"]')
    .first()
  await toggle.click()
  await page.waitForSelector("search-result", { timeout: 15_000 })
}

/**
 * Mask content that legitimately varies run to run so screenshots stay
 * stable. Beyond async flash copy, this includes anything derived from a
 * live search against a real external engine ("10s of Queries"' try, for one, points
 * at `quepid-solr.dev.o19s.com` directly) -- score badges, per-query result
 * counts, and the unrated-count bubble all reflect that live search's
 * current result set, which is not deterministic between runs (network
 * conditions, index changes, even browser-CORS-driven partial failures).
 * None of the specs using this helper are actually testing those values;
 * they're testing a modal, a toolbar, or an accordion that happens to render
 * on top of/next to a real case's query list.
 */
export function dynamicRegions(page: Page) {
  return [
    page.locator("#flash-messages"),
    page.locator(
      ".case-score, .results-score, .total-results, .notification-bubble, .scorable-score"
    )
  ]
}

/**
 * Header nav dropdown menu (e.g. "Relevancy Cases", "Books"), found by its
 * toggle button's own label text rather than list position. `#header li.dropdown`
 * has no id/data-* attribute distinguishing the case picker from the books
 * picker from the account menu, and previously these were addressed via
 * `.nth(0)` / `.nth(1)` — brittle, since a reordered or added dropdown would
 * silently point tests at the wrong menu. Filtering by the toggle text (unique
 * to each dropdown's `<li>`, including its menu contents) is stable instead.
 */
export function headerDropdownMenu(page: Page, toggleLabel: string) {
  return page
    .locator("#header li.dropdown")
    .filter({ hasText: toggleLabel })
    .locator(".dropdown-menu")
}

export function expandedCaseScreenshotOpts(page: Page) {
  // Align with migration-tour specs: mask flash + allow small font/layout drift.
  // Playwright config defaults expect.toHaveScreenshot.maxDiffPixelRatio to 0.01;
  // bare `{ mask: dynamicRegions(page) }` alone keeps 0.01 and is often too strict.
  return {
    mask: dynamicRegions(page),
    maxDiffPixelRatio: 0.025
  }
}

export async function apiHeaders(
  page: Page,
  extraHeaders: Record<string, string> = {}
): Promise<Record<string, string>> {
  const csrf = await page.evaluate(
    () => document.querySelector('meta[name="csrf-token"]')?.getAttribute("content") ?? ""
  )
  return { Accept: "application/json", "X-CSRF-Token": csrf, ...extraHeaders }
}

/** Create a case on the caller's authenticated, CSRF-bearing document. */
export async function createCaseViaApi(page: Page, caseName: string): Promise<number> {
  const response = await page.request.post("api/cases", {
    data: { case_name: caseName },
    headers: await apiHeaders(page, { "Content-Type": "application/json" })
  })
  expect(response.ok()).toBeTruthy()
  const caseId = Number((await response.json()).case_id)
  expect(caseId).toBeGreaterThan(0)
  return caseId
}

/** Navigate before reading CSRF; no case-workbench readiness is required. */
export async function createDisposableCase(page: Page, label: string): Promise<number> {
  await page.goto("cases")
  await page.waitForSelector("body", { timeout: 15_000 })
  return createCaseViaApi(page, `Playwright ${label} Scratch ${Date.now()}`)
}

/**
 * Clone CASE_ID (queries, ratings and its static-search try) into a disposable case and open it.
 * The caller deletes the returned case in an afterAll.
 */
export async function cloneRichCase(page: Page, label: string): Promise<number> {
  await page.goto(`case/${CASE_ID}`)
  const headers = await apiHeaders(page, { "Content-Type": "application/json" })
  const source = await page.request.get(`api/cases/${CASE_ID}`, { headers })
  expect(source.ok()).toBeTruthy()
  const response = await page.request.post("api/clone/cases", {
    headers,
    data: {
      case_id: CASE_ID,
      case_name: `Playwright ${label} Scratch ${Date.now()}`,
      clone_queries: true,
      clone_ratings: true,
      preserve_history: false,
      try_number: Number((await source.json()).last_try_number)
    }
  })
  expect(response.ok()).toBeTruthy()
  const caseId = Number((await response.json()).case_id)
  expect(caseId).toBeGreaterThan(0)
  return caseId
}

/**
 * The judgements modal offers "share case" only when the user has no books and the case no
 * teams. The account's books are shared dev-DB state, so serve the catalog's empty form
 * (only the leading "None" row) rather than depend on how many books exist.
 */
export async function stubEmptyBookCatalog(page: Page, caseId: number) {
  await page.route(`**/cases/${caseId}/modal_catalogs/books`, (route) =>
    route.fulfill({
      status: 200,
      contentType: "text/html",
      body: '<ul data-book-catalog><li data-judgements-core-target=item data-judgements-core-book-id-param="" data-action="click->judgements-core#selectBook"><em>None (disconnect from any book)</em></li></ul>'
    })
  )
}

/**
 * Specs that need a team to share with create their own rather than depend on which teams the
 * shared dev DB happens to hold, which silently skipped them when there were none. The current
 * user becomes a member on creation. The caller supplies an authenticated page with a
 * CSRF-producing navigation.
 */
export async function createTeamViaApi(page: Page, name: string): Promise<number> {
  const response = await page.request.post("api/teams", {
    headers: await apiHeaders(page),
    data: { team: { name } }
  })
  expect(response.ok(), `Team "${name}" creation failed: ${response.status()}`).toBeTruthy()
  const teamId = Number((await response.json()).id)
  expect(teamId).toBeGreaterThan(0)
  return teamId
}

export async function deleteTeamViaApi(page: Page, teamId: number): Promise<void> {
  const response = await page.request.delete(`api/teams/${teamId}`, {
    headers: await apiHeaders(page)
  })
  expect(response.ok(), `Team ${teamId} cleanup failed: ${response.status()}`).toBeTruthy()
}

/**
 * Create a private connection (an AI judge or embedder needs one to reach its provider) and
 * return its id. Connections have no JSON API, so this posts the connection form. The caller
 * supplies an authenticated page with a CSRF-producing navigation.
 */
export async function createConnectionViaApi(
  page: Page,
  connection: {
    name: string
    provider: string
    base_url: string
    auth_scheme: string
    secret?: string
  }
): Promise<string> {
  const response = await page.request.post("connections", {
    headers: await apiHeaders(page),
    data: { connection },
    maxRedirects: 0
  })
  expect(response.status(), `Connection "${connection.name}" creation failed`).toBe(302)
  const id = response.headers().location?.match(/connections\/(\d+)\/edit/)?.[1]
  expect(id, `Connection "${connection.name}" redirect had no id`).toBeTruthy()
  return id!
}

/**
 * Refused while an AI judge or embedder uses it, so delete those first. A refusal redirects just
 * like a delete does, so this reads the flash the redirect leaves for the next page.
 */
export async function deleteConnectionViaApi(page: Page, connectionId: string): Promise<void> {
  const response = await page.request.delete(`connections/${connectionId}`, {
    headers: await apiHeaders(page),
    maxRedirects: 0
  })
  expect([302, 303], `Connection ${connectionId} cleanup failed`).toContain(response.status())
  const listing = await page.request.get("connections", { headers: { Accept: "text/html" } })
  expect(await listing.text(), `Connection ${connectionId} was not deleted`).toContain(
    "Connection was deleted."
  )
}

/** The caller supplies an authenticated page with a CSRF-producing navigation. */
export async function deleteCaseViaApi(page: Page, caseId: number): Promise<void> {
  const response = await page.request.delete(`api/cases/${caseId}`, {
    headers: await apiHeaders(page)
  })
  expect(
    response.ok(),
    `Case ${caseId} cleanup failed: ${response.status()} ${response.url()}`
  ).toBeTruthy()
}

/**
 * Finishing the wizard (see wizard_completion.spec.ts) permanently flips this account's
 * `completed_case_wizard` to true (PUT api/users/:id). That is account state in the shared dev
 * DB, so it outlives the run, and every later `?showWizard=true` load skips the Welcome step.
 * Wizard specs call this first so they always start from the first-time Welcome step.
 */
export async function resetCompletedCaseWizard(page: Page) {
  const headers = { ...(await apiHeaders(page)), "Content-Type": "application/json" }
  const me = await page.request.get("api/users/current", { headers })
  expect(me.ok()).toBeTruthy()
  const { id } = await me.json()

  const response = await page.request.put(`api/users/${id}`, {
    data: { user: { completed_case_wizard: false } },
    headers
  })
  expect(response.ok()).toBeTruthy()
}
