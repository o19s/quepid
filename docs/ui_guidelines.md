# Design, UI and UX guidelines

How Quepid's screens should look and behave, for contributors and the coding agents working with
them. Read this before you design or change anything a user sees. Each rule names a place that
already follows it; copy that.

How to write the code behind a screen lives elsewhere: colors, server rendering and accessibility in
the [AI coding style guide](./ai_coding_styleguide.md#10-server-rendered-views-first), and form
responses, confirmations and caching in
[DEVELOPER_GUIDE.md — Turbo navigation](../DEVELOPER_GUIDE.md#turbo-navigation).

Some older screens don't follow every rule here. Follow the rules in new UI and in the parts of a
screen you change; leave the rest for a separate change.

## 1. Look first

- Before you build a control, find where the app already does the same job and copy its structure,
  wording and behavior. The app beats your habits and beats what other products do.
- If nothing similar exists, or existing screens disagree, say so and propose one. Don't invent a
  pattern silently.
- The case workspace and the Rails pages differ on purpose; see
  [Per-surface contracts](./core_ui_implementation_reference.md#6-per-surface-contracts).

## 2. Consistency

- Things of the same kind follow one rule. If one search engine has a switch, all of them do, and
  "off" means the same for each.
- An exception needs a product decision. Ask first; don't build it and explain it in help text.
- When a new control replaces an old setting, remove the old one from the code and the docs.

## 3. Words

- A label names the thing: "PostgreSQL search", not "Allow PostgreSQL search" or "Offer Qdrant".
- A button says what it does: "Save", "Rename". The button that starts a new item is "New …", as in
  "New Book", not "Create …".
- Use the words users see elsewhere in Quepid, and never show an internal id or class name: "Solr",
  not "solr".
- Help text (`form-text`) is for what the label can't say. If the label is enough, leave it out.
- A warning states the real risk and what to do about it. Check that the advice prevents that risk.
- An error says what happened and what the user can do next: "This search engine is turned off. Ask
  your Quepid administrator to turn it on."
- A success message is short and names what changed: "Scorer created.", "Removed Anna from this book;
  12 kept.", not "Scorer was successfully created."
- An empty list says it is empty and how to add the first item; see
  `admin/proxy_allowlist_entries/index`.

## 4. Saving and confirming

- An edit form has a Save button, and everything in it, switches included, saves with it.
- A switch outside a form saves as soon as it is clicked, with no Save button; see
  `admin/search_engines/_switch`.
- Ask for confirmation before an action that deletes or archives something, or that changes what
  other users can do. Ask in both directions: turning a search engine on affects people as much as
  turning it off.
- The question names the item and the consequence: "Turn off Solr? Its existing search endpoints
  will stop returning results.", not "Are you sure?".
- Confirm is red when the action removes, stops or hides something. When it adds or restores, use
  `turbo_confirm_style: 'primary'`; see `archive_toggle_button`.
- Cancel leaves everything as it was, including the position of a switch.

## 5. Forms

- When saving fails, list the errors at the top of the form with `shared/error_messages`.
- Every field has a visible label. A placeholder only gives an example.
- Mark the optional fields with "Optional", not the required ones; see `connections/_form`.
- Never send a saved secret back to the page. Show it masked and say that leaving the field blank
  keeps it; see `connections/_form`.

## 6. Lists and pages

- Tables are `table table-sm table-hover` inside a `table-responsive` wrapper.
- An item's name links to the item. Row actions are icons at the right end, each with a `title` and an
  `aria-label`; see `ai_judges/index`.
- An item without a name shows a readable fallback, never a blank; see `SearchEndpoint#fullname`.
- A sub-page has a `btn-outline-secondary` button that names where it goes: "Back to Teams", not
  "Back".
- Times read "3 days ago", with the exact time in the user's time zone on hover: `local_time_ago`.
- Links that open a new tab have `rel="noopener"`.
- Screens work at 768px wide, and dialogs close with Escape and return focus to the control that
  opened them; see [Part 16 of the manual tests](./manual-testing/16-cross-cutting-bs5-responsive-and-accessibility.md).

## 7. Waiting and progress

- A slow action disables its button and shows a spinner until it finishes, so it can't be sent twice.
- A long job shows its progress and updates the page without a reload; see
  `books/_judging_activity_detail`.

## 8. Unavailable things

- Something that exists but can't be used stays visible, marked, and explains itself when used.
  Don't hide it, and don't let it fail with a technical error. Endpoints of a turned-off search
  engine show a "Turned off" badge.
- A disabled control says why next to it; see `books/judge_overview`.
- Leave an option out of a list only when nobody has chosen it yet.

## 9. Building blocks

| Need | Use |
| --- | --- |
| Page title and actions | `page_header`; the one create action is `page_create_button`, other actions beside it are `btn-outline-secondary` |
| Main action of a form or dialog | `btn-primary`, one per form; not `btn-success` |
| Cancel or dismiss | `btn-outline-secondary`, after the main action |
| Action that deletes or takes access away | `btn-danger` or `btn-outline-danger` |
| Dialog | `shared/_modal_shell`; confirmations use `data-turbo-confirm`, never the browser's own dialog |
| Archive, share | `archive_toggle_button`, `share_modal_button` |
| "2 teams", "1 try" counts | `relationship_count` |
| State that needs attention | `badge bg-warning text-dark` |
| Result of an action | a flash message; `notice` is for success and disappears by itself, `alert` is for problems and stays |
| List filters and pages | `shared/_index_filters`, `shared/_index_pagination` |
| Icons | Bootstrap Icons (`bi bi-…`) |

A new admin area gets its own item in the admin sidebar (`layouts/_admin_sidebar`).

## 10. Before you call it done

1. Open the screen in a browser next to the most similar existing screen and compare them.
2. Try every state: empty, on and off, cancelled, failed, and an item that is archived or turned off.
3. Read every label, question and message aloud. Is it true, and is it plain?
4. When existing screens change, take before/after screenshots with the
   [`branch-ui-diff` skill](../.agents/skills/branch-ui-diff/SKILL.md), before the next step.
5. In Claude Code, run the `ui-reviewer` agent, which reads those screenshots; elsewhere, go through
   this page yourself. Fix what it finds, and report anything that still departs from this page, and why.

When a review corrects something this page doesn't cover, propose the rule for it here.
