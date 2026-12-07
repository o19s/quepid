import { test, expect, type Page } from "@playwright/test"
import {
  apiHeaders,
  dynamicRegions,
  stubEmptyBookCatalog,
  waitForSearchSettled,
  waitForStimulusController
} from "./case_helpers"

/**
 * Permanent regression coverage for case sharing: the Stimulus
 * `share-case-core` modal on the core case toolbar, the judgements-core
 * modal bridge into it, and the Rails cases-index/teams `share-case` modal.
 *
 * This supersedes two transitional specs:
 *  - The "share-case" tests that used to live in dom_migration_screenshots.spec.ts
 *    were written to screenshot-diff the legacy share-case UI against its
 *    Stimulus replacement while both existed side by side. Commit 9eebf95c
 *    deleted the legacy share_case component entirely (app/assets/javascripts/
 *    components/share_case/*), so there is no more "before" to diff against —
 *    these are now ordinary baseline screenshots (`toHaveScreenshot`), not a
 *    migration diff.
 *  - share_case_smoke.spec.ts was an explicitly-labeled "one-off" smoke test
 *    for the full share -> unshare click flow. Its coverage is folded into
 *    the "sharing then unsharing" test below.
 */

/** Case with a team the seeded user belongs to (fresh seed: case 1, one user team). */
const SHARE_CASE_ID = Number(process.env.QUEPID_E2E_SHARE_CASE_ID || 1)

async function gotoCase(page: Page, caseId = SHARE_CASE_ID) {
  await page.goto(`case/${caseId}`)
  await page.waitForSelector("#case-actions, .results-list-element li, .modal.show", {
    timeout: 20_000
  })
  // Case 1 ("SOLR CASE") uses a real external Solr host. `.search-feedback`
  // ("Bootstrapping Queries" / "Updating Queries: X / Y") is toggled with
  // `d-none`, so while visible it occupies real layout space -- see the identical wait in
  // case_helpers.ts's gotoCase() for why `state: 'hidden'` alone
  // isn't enough (two elements share the class).
  await waitForSearchSettled(page)
}

// Narrow the index to this case's row; it need not be on the first page.
async function gotoCasesIndex(page: Page, caseId: number) {
  await page.goto(`cases?q=${caseId}`)
  await page.waitForSelector("table tbody tr", { timeout: 20_000 })
}

async function caseApiHeaders(page: Page) {
  if (!page.url().includes("/case/")) {
    await page.goto(`case/${SHARE_CASE_ID}`)
    await page.waitForSelector("#case-actions", { timeout: 20_000 })
  }
  return apiHeaders(page, { "Content-Type": "application/json" })
}

async function fetchTeams(page: Page): Promise<Array<{ id: number; name: string }>> {
  const teamsResponse = await page.request.get("/api/teams", {
    headers: await caseApiHeaders(page)
  })
  expect(teamsResponse.ok()).toBeTruthy()
  const payload = await teamsResponse.json()
  return Array.isArray(payload.teams) ? payload.teams : []
}

async function shareCaseWithTeam(page: Page, caseId: number, teamId: number) {
  const headers = await caseApiHeaders(page)
  const response = await page.request.post(`/api/teams/${teamId}/cases`, {
    data: { id: caseId },
    headers
  })
  expect(response.ok()).toBeTruthy()
}

async function unshareCaseFromTeam(page: Page, caseId: number, teamId: number) {
  const headers = await caseApiHeaders(page)
  const response = await page.request.delete(`/api/teams/${teamId}/cases/${caseId}`, {
    headers
  })
  expect(response.ok() || response.status() === 204).toBeTruthy()
}

async function shareCaseWithAllTeams(page: Page, caseId: number) {
  const teams = await fetchTeams(page)
  for (const team of teams) {
    await shareCaseWithTeam(page, caseId, team.id)
  }
}

async function unshareAllTeamsFromCase(page: Page, caseId: number) {
  const teams = await fetchTeams(page)
  for (const team of teams) {
    await unshareCaseFromTeam(page, caseId, team.id)
  }
}

async function openCasesIndexShareModalForCase(page: Page, caseId: number) {
  await gotoCasesIndex(page, caseId)
  await waitForStimulusController(page, "#shareCaseModal", "share-case")
  const shareBtn = page.locator(`button[data-share-case-id-value="${caseId}"]`)
  await expect(shareBtn).toBeVisible({ timeout: 15_000 })
  await shareBtn.click()
  const modal = page.locator("#shareCaseModal.show, .modal.show").first()
  await expect(modal).toContainText(/Share Case/i)
  return modal
}

async function openCoreShareModal(page: Page) {
  await page.getByText("Share case", { exact: true }).click()
  const modal = page.locator("#shareCaseModal.show, .modal.show").first()
  await expect(modal).toContainText(/Share Case/i)
  await expect(modal.locator('[data-share-case-core-target="loading"]')).toBeHidden({
    timeout: 15_000
  })
  return modal
}

// Tests share and unshare SHARE_CASE_ID; restore it even when a test fails part-way.
test.afterEach(async ({ page }) => {
  await unshareAllTeamsFromCase(page, SHARE_CASE_ID)
})

/** Mask async flash copy so screenshots stay stable across runs. */
function shareCaseScreenshotOpts(page: Page) {
  return { mask: dynamicRegions(page), maxDiffPixelRatio: 0.025 }
}

test.describe("core case toolbar: share-case modal (share-case-core Stimulus controller)", () => {
  test("share case button is visible in the toolbar", async ({ page }) => {
    await page.setViewportSize({ width: 1280, height: 900 })
    await gotoCase(page)
    await page
      .locator('#case-actions, [data-bs-target="#shareCaseModal"]')
      .first()
      .scrollIntoViewIfNeeded()
    await expect(page.getByText("Share case", { exact: true })).toBeVisible()
    await expect(page).toHaveScreenshot("share-case-toolbar.png", shareCaseScreenshotOpts(page))
  })

  test("modal lists a shareable team when one exists", async ({ page }) => {
    await unshareAllTeamsFromCase(page, SHARE_CASE_ID)
    await page.setViewportSize({ width: 900, height: 900 })
    await gotoCase(page)
    const modal = await openCoreShareModal(page)

    const shareable = modal.locator("#share-case-shareable-list [data-team-id]")
    expect(
      await shareable.count(),
      "seed data must include at least one team the current user belongs to, not already sharing this case"
    ).toBeGreaterThan(0)

    await page.setViewportSize({ width: 900, height: 820 })
    await expect(page).toHaveScreenshot(
      "share-case-modal-with-shareable.png",
      shareCaseScreenshotOpts(page)
    )
  })

  test("selecting a shareable team enables the share submit button", async ({ page }) => {
    await unshareAllTeamsFromCase(page, SHARE_CASE_ID)
    await page.setViewportSize({ width: 900, height: 900 })
    await gotoCase(page)
    const modal = await openCoreShareModal(page)

    const shareableItems = modal.locator("#share-case-shareable-list [data-team-id]")
    expect(
      await shareableItems.count(),
      "seed data must include at least one team not already sharing this case"
    ).toBeGreaterThan(0)

    await shareableItems.first().click()
    await expect(modal.locator("#share-case-submit")).toBeVisible()

    await page.setViewportSize({ width: 900, height: 820 })
    await expect(page).toHaveScreenshot(
      "share-case-modal-shareable-selected.png",
      shareCaseScreenshotOpts(page)
    )
  })

  test("modal hides the no-teams prompt once every team already shares the case", async ({
    page
  }) => {
    await shareCaseWithAllTeams(page, SHARE_CASE_ID)
    await page.setViewportSize({ width: 900, height: 900 })
    await gotoCase(page, SHARE_CASE_ID)
    const modal = await openCoreShareModal(page)

    // Commit 095a9e1a reserves the "no teams" hero for users with zero teams
    // at all — a team that already shares this case still means the user
    // has a team, so the hero (and the now-empty share picker) stay hidden
    // and the shared-teams list is what's shown instead.
    await expect(modal.locator("#share-case-shareable-list [data-team-id]")).toHaveCount(0)
    await expect(modal.locator('[data-share-case-core-target="emptyShareable"]')).toBeHidden()
    await expect(modal.locator('[data-share-case-core-target="sharePicker"]')).toBeHidden()
    await expect(modal.locator('[data-share-case-core-target="sharedSection"]')).toBeVisible()

    await page.setViewportSize({ width: 900, height: 820 })
    await expect(page).toHaveScreenshot(
      "share-case-modal-no-shareable.png",
      shareCaseScreenshotOpts(page)
    )

    await unshareAllTeamsFromCase(page, SHARE_CASE_ID)
  })

  test("selecting a shared team enables the unshare submit button", async ({ page }) => {
    await shareCaseWithAllTeams(page, SHARE_CASE_ID)
    await page.setViewportSize({ width: 900, height: 900 })
    await gotoCase(page, SHARE_CASE_ID)
    const modal = await openCoreShareModal(page)

    const shared = modal.locator("#share-case-shared-list .list-group-item-success").first()
    await expect(shared).toBeVisible()
    await shared.click()
    await expect(modal.locator("#unshare-case-submit")).toBeVisible()

    await page.setViewportSize({ width: 900, height: 820 })
    await expect(page).toHaveScreenshot(
      "share-case-modal-unshare-selected.png",
      shareCaseScreenshotOpts(page)
    )

    await unshareAllTeamsFromCase(page, SHARE_CASE_ID)
  })

  test("sharing then unsharing a case updates the toolbar team lists", async ({ page }) => {
    const teams = await fetchTeams(page)
    expect(
      teams.length,
      "seed data must include at least one team the current user belongs to for share-case coverage"
    ).toBeGreaterThan(0)

    // Start from a known "not shared" state so the flow below is deterministic
    // regardless of what earlier tests/runs left behind.
    await unshareAllTeamsFromCase(page, SHARE_CASE_ID)

    await gotoCase(page, SHARE_CASE_ID)
    const modal = await openCoreShareModal(page)

    const shareable = modal.locator("#share-case-shareable-list [data-team-id]")
    await expect(shareable.first()).toBeAttached({ timeout: 5_000 })
    const teamId = await shareable.first().getAttribute("data-team-id")
    const teamName = (await shareable.first().textContent())?.trim() ?? ""

    await shareable.first().click()
    await expect(modal.locator("#share-case-submit")).toBeVisible()
    await modal.locator("#share-case-submit").click()
    await expect(modal.locator(".alert-success")).toContainText("shared", { timeout: 10_000 })
    await expect(modal.locator(`#share-case-shared-list [data-team-id="${teamId}"]`)).toBeVisible()

    const shared = modal
      .locator("#share-case-shared-list [data-team-id]")
      .filter({ hasText: teamName })
    await shared.first().click()
    await expect(modal.locator("#unshare-case-submit")).toBeVisible()
    await modal.locator("#unshare-case-submit").click()
    await expect(modal.locator(".alert-success")).toContainText("unshared", { timeout: 10_000 })

    await modal.getByRole("button", { name: "Cancel" }).click()
    await expect(modal).toBeHidden({ timeout: 5_000 })
  })

  test('judgements modal "share case" link opens the core share modal', async ({ page }) => {
    await unshareAllTeamsFromCase(page, SHARE_CASE_ID)
    await stubEmptyBookCatalog(page, SHARE_CASE_ID)
    await page.setViewportSize({ width: 900, height: 900 })
    await gotoCase(page, SHARE_CASE_ID)
    await page
      .locator('button[data-bs-target="#judgementsModal"]')
      .getByText("Judgements", { exact: true })
      .click()
    const judgementsModal = page.locator("#judgementsModal.show, .modal.show").first()
    await expect(judgementsModal).toBeVisible()
    const shareCaseLink = judgementsModal.getByText("share this case", { exact: true })
    await expect(shareCaseLink).toBeVisible({ timeout: 15_000 })
    await shareCaseLink.click()
    await expect(judgementsModal).toBeHidden({ timeout: 10_000 })

    const shareModal = page.locator("#shareCaseModal.show")
    await expect(shareModal).toBeVisible()
    await expect(shareModal.locator('[data-share-case-core-target="loading"]')).toBeHidden({
      timeout: 15_000
    })
    await expect(
      shareModal.locator("#share-case-shareable-list [data-team-id]").first()
    ).toBeAttached({
      timeout: 5_000
    })
  })
})

test.describe("cases index: share-case modal (Rails select + form POST)", () => {
  test("defaults to disabled submit buttons", async ({ page }) => {
    await unshareAllTeamsFromCase(page, SHARE_CASE_ID)
    await page.setViewportSize({ width: 900, height: 900 })
    const modal = await openCasesIndexShareModalForCase(page, SHARE_CASE_ID)

    // Rails index/teams: <select> + always-visible disabled footers (not core list-group).
    const teamSelect = modal.locator("select#share-case-team")
    await expect(teamSelect).toBeVisible()
    await expect(teamSelect.locator("option").first()).toHaveText(/Select a team/i)
    await expect(modal.locator("#share-case-submit")).toBeVisible()
    await expect(modal.locator("#unshare-case-submit")).toBeVisible()
    await expect(modal.locator("#share-case-submit")).toBeDisabled()
    await expect(modal.locator("#unshare-case-submit")).toBeDisabled()
  })

  test("enables the share submit button once a team is selected", async ({ page }) => {
    await unshareAllTeamsFromCase(page, SHARE_CASE_ID)
    await page.setViewportSize({ width: 900, height: 900 })
    const modal = await openCasesIndexShareModalForCase(page, SHARE_CASE_ID)

    const teamSelect = modal.locator("#share-case-team")
    // The team <select> arrives with the modal's Turbo Frame; count its options once it's there.
    await expect(teamSelect).toBeVisible()
    const options = teamSelect.locator("option")
    expect(await options.count()).toBeGreaterThan(1)
    const value = await options.nth(1).getAttribute("value")
    // eslint-disable-next-line playwright/prefer-web-first-assertions -- value is selected below
    expect(
      value,
      "seed data must give the share team <select> at least one selectable team option"
    ).toBeTruthy()

    await teamSelect.selectOption(value as string)
    await expect(modal.locator("#share-case-submit")).toBeEnabled()
  })

  test("enables the unshare submit button once a shared team is selected", async ({ page }) => {
    await shareCaseWithAllTeams(page, SHARE_CASE_ID)
    await page.setViewportSize({ width: 900, height: 900 })
    const modal = await openCasesIndexShareModalForCase(page, SHARE_CASE_ID)

    // The shared-team list arrives with the modal's Turbo Frame, so wait for it rather than counting.
    const shared = modal.locator("#share-case-shared-list [data-team-id]").first()
    await expect(
      shared,
      "seed data must include at least one team already sharing this case for the unshare-selected flow"
    ).toBeVisible()

    await shared.click()
    await expect(modal.locator("#unshare-case-submit")).toBeEnabled()
  })
})
