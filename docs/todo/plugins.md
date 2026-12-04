# Plugins — implementation plan

Implements [ADR 0011](../adr/0011-plugins.md). Section numbers like §2.4 refer to the ADR.

**Scope:** the plugin system in core (batches 1–6), then the two example plugins in their own
repositories (batch 7), and a fit check of the MCP server against the contract (batch 8). Each batch is one reviewable PR and leaves Quepid working with no
plugins installed. Batches 1–6 are in order; 7 and 8 need 1–6 and are independent of each other.

> **Decision needed before batch 1:** does this land in o19s/quepid, or on the fork only? Batch 1
> is useful upstream on its own either way.

## 1. What already exists (and what we reuse)

| Piece | Location | Reuse |
| --- | --- | --- |
| Mounted engines | `config/routes.rb:11-26` (ActiveStorageDB, OasRails, MissionControl, Blazer, RailsPulse) | same `mount` pattern |
| `main_app.` in a layout shared with an engine | `app/views/layouts/blazer/application.html.erb:43` | copy the pattern |
| Sidebar item partial | `app/views/layouts/_sidebar_item.html.erb` | one call per plugin |
| Active-link helper | `ApplicationHelper#make_active?` (`app/helpers/application_helper.rb:124`) | `path: "plugins/<name>"` |
| Small-screen menu | `app/views/layouts/_header_navigation.html.erb` (`d-lg-none` items) | one item per plugin |
| Admin section | `Admin::AdminController`, `app/views/layouts/_admin_sidebar.html.erb`, `namespace :admin` (`config/routes.rb:236`) | copy `Admin::AnnouncementsController` |
| API-key lookup | `ApiKeyAuthenticatable#authenticator` (`app/controllers/concerns/api_key_authenticatable.rb`) | same lookup |
| Locked-user rule | `Authentication::CurrentUserManager#check_current_user_locked!` | same rule |
| Per-user scopes | `ForUserScope` (`app/models/concerns/for_user_scope.rb`), `User#cases_involved_with`… | plugins call these |
| Non-reloaded `lib` file required at boot | `require 'db_adapter_env'` in `config/application.rb` | same for the registry |
| Jobs | Solid Queue (`config.active_job.queue_adapter = :solid_queue`) | as-is |

## 2. Batches

### Batch 1 — `main_app.` on the shared layout's route helpers

Behaviour-preserving; no plugin code yet. Without it, no plugin page can use Quepid's layout.

- Prefix every route helper (`*_path`, `*_url`, not `asset_path`) with `main_app.` in the layout
  and everything it renders: `layouts/application.html.erb`, `_head_common`, `_case_head`,
  `_case_workspace`, `_header`, `_header_core_app`, `_header_navigation`, `_header_help_links`,
  `_sidebar`, `_sidebar_styles`, `_footer`, `shared/_account_dropdown`, `shared/_confirm_modal`,
  `shared/_relationship_popover_templates`, and anything those render in turn.
- Include engine route proxies used there (`blazer_path`, `mission_control_jobs_path`,
  `oas_rails_path`): they are main-app helpers too and become `main_app.…`.
- Leave `_admin_sidebar` and admin layouts for batch 4 only if the plugin admin page needs them;
  they are not rendered by plugin pages.

**Acceptance**

- `grep` over those files finds no bare route helper (record the command in the PR).
- Full Rails test suite passes in the `app` container.
- Screenshot diff ([docs/screenshot_review.md](../screenshot_review.md)) of home, cases, case
  workspace, books and admin shows no change.
- Final check is in batch 3: a plugin page renders with this layout.

### Batch 2 — the registry, `Quepid::Plugins`

- `lib/quepid/plugins.rb`: `Quepid::Plugins` with `API_VERSION = 1` and
  - `register(name:, engine:, quepid_api:, label: nil, icon: nil, description: nil)`, which
    raises `Quepid::Plugins::Error` with the plugin's name when: `quepid_api != API_VERSION`;
    `name` not `/\A[a-z][a-z0-9_]*\z/`; name already registered; `label` given without `icon`
    or the reverse; `engine.root.join('db/migrate')` exists. Stores a frozen `Plugin` struct with
    `gem_name`/`gem_version` from the `Gem.loaded_specs` entry whose `full_gem_path` is
    `engine.root` (nil if none, e.g. a non-gem engine in tests).
  - `all`, `find(name)`, `pages?` on the struct (`label.present?`).
  - `reset!` for tests only.
- `config/application.rb`: `autoload_lib(ignore: %w[assets tasks quepid])` and
  `require 'quepid/plugins'` next to `require 'db_adapter_env'`.
- Check first that no existing file under `lib/quepid/` would lose autoloading (there is none
  today).

**Acceptance**

- `test/lib/quepid/plugins_test.rb` covers each rejection above and a successful register.
- The app boots with no plugins; full suite passes.

### Batch 3 — mounting, navigation, and a test plugin

- `config/routes.rb`: mount every registered plugin at `plugins/<name>` (§2.4). Batch 4 adds the
  enabled constraint; here every registered plugin is mounted.
- `_sidebar.html.erb`: after the core items, one `layouts/sidebar_item` per plugin with pages,
  `url: main_app.url_for(…)`-free: use `"#{main_app.root_path}plugins/#{p.name}"` so it works
  with a relative URL root. Same items in `_header_navigation.html.erb`'s small-screen list.
- **Test plugin** `test/plugins/quepid-dummy_plugin/`: a minimal gem (gemspec, `isolate_namespace`
  engine, one controller inheriting `::ApplicationController` with an `index` that lists
  `current_user.cases_involved_with` names, one view, and one endpoint-only Rack app registered as
  a second plugin). Added to `Gemfile` as
  `gem 'quepid-dummy_plugin', path: 'test/plugins/quepid-dummy_plugin', group: :test`, so only
  the test environment loads it (the `Gemfile.lock` gains this entry).
- Integration tests (`test/integration/plugins_test.rb`):
  - logged-out `GET /plugins/dummy` redirects to login;
  - logged-in it renders inside the Quepid layout (sidebar present, Dashboard link points at `/`),
    shows only that user's cases, and marks the plugin's sidebar item active;
  - the endpoint-only plugin has no sidebar item.

**Acceptance**

- Tests above pass; full suite passes.
- In dev (no test plugin loaded) the sidebar is unchanged — screenshot diff.

### Batch 4 — enable/disable and the admin page

- Migration: `plugin_settings` (`name` string limit 191 not null, unique index
  `index_plugin_settings_on_name`; `enabled` boolean not null default true; timestamps).
  Adapter-neutral (MySQL and PostgreSQL), as every migration here.
- `PluginSetting` model; `Quepid::Plugins.enabled?(name)` (no row → true) and
  `enabled_with_pages` (one query for all rows).
- Routes: wrap each mount in `constraints(->(_) { Quepid::Plugins.enabled?(p.name) })`.
- Sidebar and small-screen menu use `enabled_with_pages`.
- `Admin::PluginsController` (`index`, `update` toggling `enabled`, `destroy` for rows of
  uninstalled plugins), `resources :plugins, only: %i[index update destroy]` in
  `namespace :admin`, a "Plugins" item in `_admin_sidebar.html.erb`. Columns per §2.8. Follow
  the announcements admin page's markup.
- Tests: model; controller (non-admin refused; toggle creates/updates the row; destroy only for
  uninstalled names); integration: disable the test plugin → its URL is 404 and its sidebar item
  is gone; enable → back, no restart.
- Manual-testing scenario for the admin page in `docs/manual-testing/` (use the
  `manual-testing` skill's format and add it to `tracking.yml`).

**Acceptance**

- Tests above pass; full suite passes on MySQL and PostgreSQL.
- Admin page compared visually with the Announcements page before calling it done.

### Batch 5 — `Quepid::Plugins.user_for(request)`

- Reads the `Authorization: Bearer` token, finds the `ApiKey` as `authenticator` does, returns
  its user unless the user is locked; nil otherwise. Core's `ApiKeyAuthenticatable` is not
  touched.
- `ApplicationGateway#resolve` on `mcp-server-actionmcp` (#1953) does exactly this. Whichever
  merges second switches the gateway to call `Quepid::Plugins.user_for`.
- The test plugin's Rack endpoint uses it; integration tests: no header → 401, unknown key →
  401, valid key → 200 with that user's data, locked user's key → 401.

**Acceptance:** tests pass; full suite passes.

### Batch 6 — installing plugins, and the author's guide

- `.gitignore`: `/Gemfile.plugins`, `/Gemfile.plugins.lock`, `/plugins/`.
- `Gemfile.plugins.example` (tracked) showing `eval_gemfile 'Gemfile'` and the three source
  forms (`path: 'plugins/<name>'`, `git:`, version).
- **Dev:** the app container mounts only this checkout, so `path:` gems outside it are not
  visible. Plugin checkouts go in the git-ignored `plugins/` directory (a real clone, not a
  symlink to a sibling repo). `bin/docker` and Compose stay unchanged; document running
  `docker compose exec app env BUNDLE_GEMFILE=Gemfile.plugins bundle install` and restarting the
  server with `BUNDLE_GEMFILE` set via `.env` (check that Compose passes it through; if not,
  record the blocker and ask before changing Compose).
- **Prod:** `Dockerfile.prod` copies `Gemfile*` (picks up `Gemfile.plugins*` when present) and,
  when `Gemfile.plugins` exists, records it as the bundle's Gemfile in config the runtime stage
  carries (`bundle config set --local gemfile Gemfile.plugins`, written where `BUNDLE_APP_CONFIG`
  points). Verify with two image builds: without `Gemfile.plugins` (unchanged) and with the test
  plugin listed (it boots and serves `/plugins/dummy`).
- `docs/plugins.md`: the requirements (§2.2) as a checklist, registration code, install steps
  for dev and prod, enable/disable, the trust warning, and how to run a plugin's tests inside
  the Quepid container. Link it from `docs/README.md` and `docs/operating_documentation.md`.

**Acceptance**

- Both image builds succeed and behave as described.
- A plugin cloned into `plugins/` installs and appears in dev following `docs/plugins.md` alone.

### Batch 7 — QueryAtlas plugin (repository `quepid-query_atlas`)

- Gem skeleton: engine `QueryAtlas::Engine`, `isolate_namespace`, registration per §2.4.
- `QueryAtlas::Sampler`: port of `../QueryAtlas/app/core.py` for CSV input — column guessing,
  junk filter (`length < 2`), head/torso/tail cuts by cumulative traffic, the four methods,
  md5(`"<seed>:<query>"`) ordering so a recipe gives the same rows as the Python app. Port
  `tests/test_core.py` to Minitest, plus one cross-check: a fixture CSV and recipe whose output
  is compared with the Python app's CSV for the same recipe.
- Pages (`SamplesController < ::ApplicationController`): upload (parsed in the request, not
  stored; size limit), strata summary and judging budget, sample form, preview, then
  "Create case" (owner `current_user`, one `Query` per sampled query, through the models),
  "Download CSV", "Download recipe".
- Out: Parquet input, adding to an existing case.

**Acceptance:** its tests pass inside the Quepid container; a case created from the plugin opens
in the case workspace with the sampled queries; outputs match the Python app on the fixture.

### Batch 8 — MCP server fit check (branch `mcp-server-actionmcp`, no PR)

The MCP server stays in core (o19s/quepid#1953); ADR 0011 §4 explains why: it needs tables and
a recurring job, which plugins may not bring yet. This batch checks the rest of the contract
against it, on a scratch branch off `mcp-server-actionmcp` with batches 1–6 merged in:

- Move `gem 'actionmcp'`, `app/mcp/` and `config/initializers/action_mcp.rb` into a local gem
  under `plugins/quepid-mcp/`; register `ActionMCP::Engine` as `mcp` with no label.
- Replace `ApplicationGateway::ApiKeyIdentifier#resolve`'s lookup with
  `Quepid::Plugins.user_for(request)`.
- Keep the session migration and `mcp_session_cleanup` in core for the check; note each place
  the plugin needed core to hold something for it.
- Find out whether `actionmcp` 0.204.1 has an in-memory session store, and what breaks with it.

**Output:** a short findings section appended to this plan (what fitted, what needed core,
`test/integration/mcp_server_test.rb` results at `/plugins/mcp`) as input to the plugin-tables
ADR. Nothing from the scratch branch is merged.

### Batches 9–12 — the proposed plugin types (ADR 0011 §2.9)

Not scheduled. Each starts when a real plugin needs it, and each adds one keyword to
`Quepid::Plugins.register`, entries rejected at boot when their ids collide, and a test-plugin
contribution with integration tests. A disabled plugin's contributions leave every list; records
made with them are kept.

- **Batch 9, search engine** (`search_engines:`) — **done** on `feature/plugins`, with WarpSearch
  (o19s/quepid#1870) as the first plugin. A plugin's `public/images` is served at `/images/`
  for the logos. Was: `MapperBasedSearchEngine.all` appends enabled
  plugins' definitions; `mapper_code` reads `mapper_file` from the plugin's root; logo from the
  plugin's assets. Check first whether a saved endpoint keeps a copy of the mapper code or
  re-reads it, which decides what disabling does to existing endpoints. Coordinate with ADR 0006
  (search engine adapters, branch `search-engine-adapters-plan`).
- **Batch 10, judge** (`llm_providers:`): `LlmProvider.all` appends enabled plugins' definitions;
  `LlmJudgeAdapters.for` already constantizes the `adapter` name, so a plugin class works once
  it subclasses `LlmJudgeAdapters::Base`. A judge whose provider is disabled fails its run with
  an error naming the plugin.
- **Batch 11, search backend** (`search_backends:`): `HttpClientService` asks registered
  backends (`handles?(uri)`) after `PostgresSearchService`; the proxy allowlist check applies to
  them as it does to PostgreSQL. Test through the proxy, a background run and the mapper wizard.
- **Batch 12, scorer** (`scorers:`): `bin/rails quepid:plugins:sync_scorers` creates or updates
  communal `Scorer` rows from the plugin's files, keyed by plugin and name; disabling leaves them
  in place. No writes at boot.

## 3. Risks to check early

- **Helpers inside an isolated engine.** The layout also calls app helpers (`make_active?`,
  `desktop_mode?`, `show_sidebar`, `sidebar_partial`). A controller inheriting
  `::ApplicationController` should keep them; batch 3's integration test proves it.
- **Route constraint cost.** `enabled?` runs one query per request to a plugin URL. Fine at
  Quepid's scale; cache only if a profile says so.
- **Gem and `Gemfile.lock` drift.** A plugin's dependencies resolve together with Quepid's;
  a conflicting version fails `bundle install`, which is the right place to fail.
