# MCP server

Quepid can serve an [MCP](https://modelcontextprotocol.io) endpoint so AI agents and MCP clients
(Claude Code, MCP Inspector, the MCP SDKs) can read and change Quepid data. It is built on
[Action MCP](https://github.com/seuros/action_mcp) (gem `actionmcp`), a Rails engine.

## Endpoint

The server is always mounted at `/mcp`. Every request needs an API key (below).

## Authentication

The server takes the same personal API keys as the REST API (Profile → API keys), sent as
`Authorization: Bearer <key>`. A missing or unknown key, or a locked user, gets `401`
(`ApplicationGateway`).

Each request sees exactly what the key's owner sees in Quepid: their own cases, books, search
endpoints and scorers, plus those shared with one of their teams (the `*_involved_with` scopes
on `User`). Communal scorers are visible to everyone. Administrators get no extra rows. A record
the owner cannot see is reported as "not found".

## Connecting a client

```sh
claude mcp add --transport http quepid http://localhost:3000/mcp --header "Authorization: Bearer <key>"
```

The server speaks MCP protocol version `2025-11-25` over Streamable HTTP. Clients open a
session (`Mcp-Session-Id`); sessions are stored in the database (`action_mcp_sessions`), so they
work behind several Puma workers. Action MCP also stores every request and response of a
session, tool results included, in `action_mcp_session_messages`. A recurring job
(`mcp_session_cleanup` in `config/recurring.yml`) deletes sessions, with their messages, once
they have had no message for a day.

Requests from a browser page on another origin get `403`; non-browser clients send no `Origin`
and are unaffected. To allow a browser-based client, set `allowed_origins` in
`config/initializers/action_mcp.rb`.

## What it publishes

**Read tools**, scoped to the key's owner. Tools that can return many rows take a `limit`
(default 100, at most 1000); exactly `limit` rows back means there may be more:

| Tool | Returns |
| --- | --- |
| `list_cases` | cases, most recently updated first, with `query_count`; `archived: true` for the archived ones |
| `list_queries` | the queries of a case |
| `list_ratings` | the case's ratings for one query |
| `list_tries` | the tries of a case, newest first, with their settings and `curator_vars` |
| `list_snapshots` | the stored runs of a case, newest first, optionally of one try |
| `get_snapshot_scores` | per-query score, result count and HTTP status of a snapshot |
| `get_snapshot_docs` | the top k documents of a snapshot's searches with their current rating; `unrated_only`, `query_ids` |
| `list_query_doc_pairs` | the query/document pairs of a book (`document_fields` on request), paged with `after_id` |
| `list_judgements` | the judgements of a book's pairs, paged with `after_id` |
| `list_scorers`, `list_search_endpoints`, `list_books`, `list_teams` | what tools can refer to by id |
| `get_scorer` | one scorer with its code, to check how a score is computed |

Search endpoints come without credentials, custom headers, options or mapper code; snapshot
documents without `fields` or `explain`. There is no user tool, so `owner_id`/`user_id` are
plain ids. AI judges are not published.

**Write tools**, mirroring the REST API:

- cases: `create_case`, `update_case`, `archive_case`, `unarchive_case`,
  `share_case_with_team`, `unshare_case_from_team`
- queries and ratings: `create_query`, `update_query`, `delete_query`, `rate_document`,
  `delete_rating`
- books: `create_book`, `update_book` (also the rank depth judges stay within, and the judgement merge rule and tiers; a change re-syncs
  the book's cases), `share_book_with_team`, `copy_case_ratings_to_book` (a case's ratings made
  or imported before it had a book become the key owner's judgements; `unchanged_since` skips
  ratings a judge sync has since rewritten; `dry_run` counts)
- scorers: `update_scorer` (name or code of a scorer you own, as the REST API allows; existing
  snapshots keep their scores)
- judging: `populate_book` (sends a snapshot's top k to the case's book, as the case page's book
  sync does), `run_book_judges` (starts the book's AI judges, as the book page's Run does; spends
  their LLM calls), `book_judging_status` (read-only). The agent never rates: Quepid's judges do,
  and their judgements reach the case's ratings
- tries and runs: `create_try` (copies a parent try; only an existing search endpoint the user
  can see), `run_case_evaluation` (queues `RunCaseEvaluationJob`; runs need `bin/jobs`)
- search endpoints: `create_search_endpoint` (owned by the key's user; no credentials, headers or
  mapper code, which stay in the UI). Background runs fetch `endpoint_url` from the Quepid server,
  so give the address the server reaches, not your browser's `localhost`

Tools look records up through the same scopes as the read tools, so they can only change what
the key's owner can reach. They record the same Ahoy analytics events as the matching REST
endpoints (`ApplicationMCPTool#with_ahoy_tracker`). MCP clients are programmatic, so their events are exempt
from Ahoy's bot filtering (`config/initializers/ahoy.rb`); MCP requests create no Ahoy visits.

**Prompts**, playbooks in `app/mcp/skills/quepid/<name>/SKILL.md` served as MCP prompts:

- `diagnose-case` (read-only): worst, failed and empty queries, unrated documents in the top k,
  change since the previous run, and what to fix first.
- `run-experiment`: baseline, one change per try, server run, per-query comparison, best try.

Neither rates documents: they report unrated documents for a person to rate in Quepid. In
Claude Code they show up as `/mcp__quepid__diagnose-case` and `/mcp__quepid__run-experiment`.

## Examples

You don't write these calls yourself: you ask the assistant in plain words, and it turns the
question into calls like the ones below. The ids come from the sample data.

> **You:** Which searches did worst in the last run of "10s of Queries"? I want to start tuning there.
>
> **Assistant:** "official" (0.37), "c" (0.38) and "discharge" (0.39). All three returned 10
> results, so the problem is ranking, not missing matches.

```text
list_cases           {"limit": 10}
list_snapshots       {"case_id": 6, "limit": 1}
get_snapshot_scores  {"snapshot_id": 16}
```

> **You:** Set up a case called "Movie search", graded with nDCG@10, with the query "star wars";
> I'm after the original 1977 film. Document 11 is a perfect match.
>
> **Assistant:** Done. The case is created, the query added with that information need, and
> document 11 rated 3.
>
> **You:** Actually, drop that rating, I'll redo it later. Rename the case to "Movie search (title
> boost)", run it nightly, and share it with my team.
>
> **Assistant:** Rating removed, case renamed and set to nightly, and shared with OSC.

```text
list_scorers         {}
create_case          {"case_name": "Movie search", "scorer_id": 1}
create_query         {"case_id": 20, "query_text": "star wars", "information_need": "The original 1977 film"}
rate_document        {"query_id": 36, "doc_id": "11", "rating": 3}
delete_rating        {"query_id": 36, "doc_id": "11"}
update_case          {"case_id": 20, "case_name": "Movie search (title boost)", "nightly": true}
list_teams           {}
share_case_with_team {"case_id": 20, "team_id": 1}
```

Each call returns the record it changed, so the assistant takes the new case's and query's ids
from the answers. A few things worth knowing:

- Adding a query the case already has returns the existing one instead of a duplicate.
- Rating a document again replaces its earlier rating.
- If the case draws on a book, each rating is also copied into the book as a judgement, just as
  when you rate in Quepid.

## Code

- `config/initializers/action_mcp.rb`: server instructions, session store
- `config/routes.rb`: the conditional `mount ActionMCP::Engine, at: '/mcp'`
- `app/mcp/application_gateway.rb`: API-key authentication
- `app/mcp/application_mcp_tool.rb`: scoped lookups, JSON shapes and analytics shared by the tools
- `app/mcp/tools/`: one class per tool; `app/mcp/prompts/`: one class per skill
- `db/migrate/20261203120000_create_action_mcp_sessions.rb`: the session tables (the gem's own
  migration sets JSON column defaults, which MySQL rejects)
- `test/integration/mcp_server_test.rb`

List what the server publishes with:

```sh
docker compose exec app bin/rails action_mcp:list
```

When a tool returns a model, list its columns explicitly (`as_json(only: ...)`); keep credential
columns out.
