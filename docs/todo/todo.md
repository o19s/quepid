# Todo

**Last updated:** 2026-11-28

Outstanding follow-ups from the AngularJS removal, which landed on `main` in
`8d4fc1cd` (#1842). Open parity decisions stay here; restructuring and
`[PREEXISTING]` bugs, hardening and cleanup are in
[after-angular-removal.md](after-angular-removal.md). When something is fixed, remove its entry — do not add a completed section or keep resolved items for history.

Items requiring unresolved team decisions retain a **Decision needed** note.

Every actionable item carries a provenance marker: `[MIGRATION]` means it was
introduced by or is required to complete AngularJS removal, `[MIGRATION-FOLLOWUP]`
means it is related cleanup but not necessarily a migration regression, and
`[PREEXISTING]` means it predates the AngularJS removal. Use these markers when
choosing migration work; do not treat pre-existing defects as migration regressions.
The pre-migration baseline is `be9b319a` (`main` before the Bootstrap 3→5 and
AngularJS-removal work began). Later `main` commits already include migration
changes, so don't use them to decide provenance.

Ratings appear as `P2 I3 C1` beside each item.

| Rating | 0 | 1 | 2 | 3 |
| --- | --- | --- | --- | --- |
| **P — Priority** (lower is more urgent) | Critical | High | Normal | Opportunistic |
| **I — Simplification impact** (higher is more benefit) | Little or no code reduction | Local simplification | Removes duplication or complexity across several paths | Substantial reduction in wrappers, code, or maintenance burden |
| **C — Complexity / risk** (lower is easier and safer) | Trivial, isolated edit | Small change with limited regression risk | Several interacting paths or meaningful behavioral risk | Broad change, sensitive data/security contracts, or unresolved design decisions |

### [MIGRATION-FOLLOWUP] P2 I1 C2 — Case list: archive hint, owner filter, unrated frog and relative last-run time

Decided 2026-11-28 after the parity review of the case list (Legacy `8ceb99e9` against the Rails list from `aa076cb3`, inside #1642). Keeping Share and Archive as the only row actions, and the three-decimal score, is recorded in [NOT-DOING.md](NOT-DOING.md#case-list-row-actions-and-score-precision).

1. **Archive confirmation copy.** Keep the shared Confirm modal ("Archive <case>?") but add Legacy's explanation: the case goes into the Archived Cases filter and can be unarchived from there.
2. **Owner filter.** Add Mine / Shared with me alongside the Team select and Archived checkbox. Legacy's All / My Cases / Shared With Me Cases buttons were lost in the redesign.
3. **Unrated frog.** Restore the frog beside the score when a case has unrated results (Legacy title "Hop to it! There are unrated results!").
4. **Relative last-run time.** Show "about 2 hours ago" style times again instead of `l(…, format: :short)` ("17 Oct 14:16"), keeping the absolute time available on hover.

---

### [MIGRATION-FOLLOWUP] P2 I0 C1 — `SearchResultsController` view-state predicates disagree

`isResultsView` treats any falsy value as the default view while `renderState`
defaults only `undefined`. Define the valid state values, fix with a test, and
only then collapse to one predicate.
