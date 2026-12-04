# ADR 0011 — Plugins: Rails engines that add pages or endpoints and work on Quepid's own models

- **Status:** Proposed
- **Date:** 2026-12-04
- **Affects:** `config/application.rb`, `config/routes.rb`, `lib/quepid/plugins.rb` (new),
  `app/views/layouts/_sidebar.html.erb`, `_header_navigation.html.erb`, `_header.html.erb`,
  `_header_core_app.html.erb`, `application.html.erb` (route helpers get `main_app.`),
  `app/views/layouts/_admin_sidebar.html.erb`, `app/controllers/admin/plugins_controller.rb` (new),
  `app/models/plugin_setting.rb` + migration (new), `Dockerfile.prod`, `.gitignore`,
  `docs/plugins.md` (new)
- **Example plugins:** QueryAtlas (sibling repo `../QueryAtlas`), ported to Ruby as
  `quepid-query_atlas`, with pages; the MCP server (branch `mcp-server-actionmcp`,
  o19s/quepid#1953), with no pages, which stays in core (§4)

---

## 1. Context

New functionality reaches Quepid users slowly. A feature has to fit core's design, get through
upstream review and wait for a release before anyone can use it, and many ideas are only worth
that cost once real users have tried them. WarpSearch support (o19s/quepid#1870) is an example: a
small, self-contained search engine preset that waits on core review like any change to Quepid.

Plugins let new functionality be built, shipped and tried without that wait. Anyone can write one
in their own repository and release it on their own schedule. Each installation picks the plugins
it wants, so users get the most flexible Quepid, while core stays as it is for everyone else.
After evaluation, a plugin that proves useful can be adopted into core; one that doesn't is
dropped without core ever carrying it.

Some examples:

- **QueryAtlas** reads a query log, splits it into head / torso / tail by traffic share and draws a
  seeded sample of queries. The step after that is always the same: make a Quepid case from those
  queries and start rating. As a separate app that means a CSV export from one and an import into
  the other; as a plugin it is one page in Quepid.
- **WarpSearch** adds a search engine to the case wizard: settings plus a JavaScript mapper, with
  no change to Quepid's code.
- **An MCP server** lets agents read and change Quepid data. It needs no pages: it is an HTTP
  endpoint that clients authenticate to with an API key, and not every installation wants to run
  one. (The MCP server in o19s/quepid#1953 still stays in core for now; see §4.)

The alternatives are both worse for trying things out. Putting each tool into core grows the
codebase, the test suite and the review load for features only some installations want. Running
each as a separate service means a second login, a second deployment and copying data through
files.

What these tools need from Quepid is small: a place in the navigation (or just a URL), pages that
look like the rest of Quepid, the signed-in user or the user behind an API key, and the models
(`Case`, `Query`, `Book`, `Scorer`, `SearchEndpoint`, `Team`…) to read and create. None needs its
own tables yet. Administrators need to see what is installed and to switch a plugin off without
redeploying.

Rails already has a unit for this: the engine. Quepid mounts three (`MissionControl::Jobs`,
`Blazer`, `RailsPulse`).

## 2. Decision

### 2.1 What a plugin is

A plugin is a **Ruby gem that contains a Rails engine** and registers itself with Quepid. Plugins
are trusted code with the same rights as Quepid itself; installing one is an operator's decision,
like adding any gem.

### 2.2 Requirements for a plugin

A gem is a Quepid plugin when it meets all of these. The first three are checked at boot by
`Quepid::Plugins.register`, which raises; the rest are review rules written down in
`docs/plugins.md`.

1. **It defines a Rails engine and calls `Quepid::Plugins.register` from one of its
   initializers** (§2.4).
2. **It declares the plugin contract version it was written for** (`quepid_api: 1`). Quepid
   refuses to boot with a plugin whose version it does not implement, so an outdated plugin fails
   at startup, not on a user's click.
3. **It ships no migrations.** The engine has no `db/migrate`, and no model of its own with a
   table. State lives in Quepid's existing records, in files the user downloads, or in Active
   Storage. Own tables are a later ADR: they need naming rules, schema install and uninstall, and
   a plan for removing a plugin whose tables hold data.
4. **Its name is unique** among installed plugins, lowercase with underscores; it becomes the URL
   segment `/plugins/<name>`.
5. **Pages use `isolate_namespace`** so routes, controllers, helpers and views live under the
   plugin's module (`QueryAtlas::…`) and cannot collide with Quepid's.
6. **Page controllers inherit from `::ApplicationController`** (§2.6). Endpoint-only plugins
   authenticate every request with `Quepid::Plugins.user_for` (§2.7). No plugin route is reachable
   without one or the other.
7. **It reaches Quepid records only through the scopes core uses**: `Case.for_user(user)`,
   `Book.for_user(user)`, `current_user.cases_involved_with`, `scorers_involved_with`… never a
   bare `Case.find`. Quepid enforces nothing here; this is the plugin's job.
8. **It writes through the models**, with their validations and callbacks, not with raw SQL or
   `update_all`/`insert_all` that skip them. A plugin that needs a model change proposes it to
   core.
9. **Frontend:** server-rendered ERB on what Quepid already loads (Bootstrap, Bootstrap Icons,
   Turbo, Quepid's Stimulus controllers). Its own Stimulus controllers go through importmap: the
   engine appends its `app/javascript` to `config.importmap.paths` and pins them. It does not hook
   into Quepid's esbuild bundle.
10. **Background work uses ActiveJob**; Quepid's Solid Queue worker runs the jobs.
11. **It has tests that run inside Quepid** (the plugin's Minitest files, run from the Quepid
    container against the Quepid version it claims to support).

### 2.3 Installing

A plugin is installed by listing it in **`Gemfile.plugins`**, a git-ignored file next to the
`Gemfile` that loads Quepid's `Gemfile` and adds the plugins:

```ruby
# Gemfile.plugins
eval_gemfile 'Gemfile'
gem 'quepid-query_atlas', path: '../quepid-query_atlas'   # or git: / a released version
gem 'quepid-mcp',         git: 'https://github.com/…/quepid-mcp'
```

The installation selects it with `BUNDLE_GEMFILE=Gemfile.plugins`, so Bundler writes its own
`Gemfile.plugins.lock` and the tracked `Gemfile.lock` never changes. This matters because the
production image builds with `BUNDLE_DEPLOYMENT=1`, which refuses to install from a `Gemfile`
whose lock does not match. `Dockerfile.prod` copies `Gemfile.plugins*` when present and sets
`BUNDLE_GEMFILE` accordingly; without the file the build is unchanged.

Installing or removing a plugin is: edit `Gemfile.plugins`, `bundle install`, restart (in
Docker: rebuild the image). There is no install button and no runtime loading: Rails loads
engines at boot, and a gem that is not in the bundle cannot be loaded safely later. Switching an
installed plugin on and off needs no restart (§2.8).

### 2.4 How a plugin registers itself

Quepid provides the registry `Quepid::Plugins` in `lib/quepid/plugins.rb`. It must exist before
any engine initializer runs and must not be reloaded, so `config/application.rb` requires it
explicitly right after `autoload_lib` and adds `quepid` to `autoload_lib`'s `ignore` list (the
same way `db_adapter_env` is required today).

The plugin calls it from its engine:

```ruby
module QueryAtlas
  class Engine < ::Rails::Engine
    isolate_namespace QueryAtlas

    initializer 'query_atlas.register' do
      Quepid::Plugins.register(
        name:        'query_atlas',  # unique; URL segment /plugins/query_atlas; key for enable/disable
        types:       [ :page ],      # what it is (§2.9); shown as badges in the admin list
        label:       'Query Atlas',  # sidebar tooltip, small-screen menu, admin list; omit for no pages
        icon:        'bi-globe2',    # Bootstrap Icons class, like every core sidebar item
        description: 'Build head/torso/tail query sets from a query log and turn them into cases.',
        vendor:      'QueryAtlas',   # optional: who makes it, for the admin list
        repository:  'https://github.com/frutik/QueryAtlas',  # optional http(s) URL, linked there
        engine:      self,           # the Rack app mounted at /plugins/<name>
        quepid_api:  1
      )
    end
  end
end
```

What happens, in order:

1. **Bundler** loads the gems in `Gemfile.plugins`, so the plugin's engine class is defined.
2. **Rails initializes** the app; engine initializers run before the app's
   `config/initializers`. The plugin's initializer calls `register`.
3. **`register` validates**: contract version, unique name, no `db/migrate` under
   `engine.root`. Any failure raises and Quepid does not boot, naming the plugin and the reason.
   On success it stores a frozen entry (name, label, icon, description, engine, gem name and
   version looked up from `Gem.loaded_specs` by the engine's root).
4. **Routes are drawn** after initialization. `config/routes.rb` mounts every registered plugin
   behind an "is it enabled" constraint:

   ```ruby
   Quepid::Plugins.installed.each do |p|
     constraints(->(_req) { Quepid::Plugins.enabled?(p.name) }) do
       mount p.engine, at: "plugins/#{p.name}"
     end
   end
   ```

5. **Per request**, the sidebar lists `Quepid::Plugins.enabled_with_pages` (enabled and has a
   `label`), and a disabled plugin's URLs answer 404 like any unknown route.

### 2.5 Navigation

`_sidebar.html.erb` renders one more `layouts/sidebar_item` per enabled plugin with pages, after
the core items, with `active: make_active?(path: "plugins/#{p.name}")`; `_header_navigation.html.erb`
adds the same links to the small-screen menu. They appear in registration order (the order of
`Gemfile.plugins`). With no plugins installed, or all disabled, the sidebar renders exactly as
today. A plugin registered without `label` and `icon` is endpoint-only and never appears in the
navigation.

### 2.6 Plugin pages use Quepid's controller and layout

Plugin controllers inherit from `::ApplicationController`. That gives them login
(`require_login`), `current_user`, the locked-user check, CSRF protection, and the Quepid layout
with header and sidebar, so a plugin page looks like a Quepid page because it is rendered by the
same layout.

```ruby
module QueryAtlas
  class SamplesController < ::ApplicationController
    def create
      book = current_user.books_involved_with.find(params[:book_id]) if params[:book_id].present?
      …
    end
  end
end
```

That layout only renders inside an isolated engine if its links name the main app's routes. The
layout and the partials it renders (sidebar, headers, footer, account dropdown…) use bare route
helpers (`root_path`, `cases_path`…), which inside an engine resolve against the engine's routes
and fail. They become `main_app.root_path`,
`main_app.cases_path` and so on, as `layouts/blazer/application.html.erb` already does. In core
the output is identical.

### 2.7 Endpoint-only plugins authenticate with Quepid's API keys

A plugin that serves an API rather than pages (a Rack app, an `ActionController::API` controller,
an MCP server) has no session and no layout. Quepid gives it one helper so plugins do not each
re-implement key lookup:

```ruby
Quepid::Plugins.user_for(request)   # => the User owning the request's Bearer API key, or nil
```

It looks the key up as `ApiKeyAuthenticatable#authenticator` does and returns `nil` for a locked
user, as `check_current_user_locked!` refuses one on pages. Core's own API authentication is not
changed.

### 2.8 Admin: list and disable

**`/admin/plugins`** (`Admin::PluginsController`, a "Plugins" item in `_admin_sidebar.html.erb`)
lists every installed plugin: label (or name), description, gem name and version, contract
version, mount path, whether it has pages, and whether it is enabled. Each row has an
Enable/Disable button.

The state is one small **core** table, `plugin_settings` (`name` unique, `enabled` boolean,
timestamps), with the `PluginSetting` model. A plugin with no row is enabled, so a freshly
installed plugin works without a visit to the admin page; disabling creates or updates the row.
Rows for plugins that are no longer installed are shown as "not installed" and can be deleted.

Disabling takes effect on the next request, without a restart: the plugin's routes answer 404
(the constraint in §2.4) and it leaves the navigation. It does **not** unload the plugin's code:
its initializers have run, and jobs it already enqueued still run. A plugin whose jobs must stop
when it is disabled checks `Quepid::Plugins.enabled?(name)` at the top of `perform`. To remove a
plugin's code, uninstall it (§2.3).

`enabled?` reads `plugin_settings` (one indexed lookup); the sidebar reads all rows in one query.

### 2.9 Plugin types

A plugin contributes one or more of six things. Page and headless plugins are what §2.1–2.8
describe. The other four plug into lists Quepid already keeps in code; each needs those lists to
accept entries from registered, enabled plugins. They are proposed here and built later, one at a
time, each when a real plugin needs it.

Each is a further keyword of the same `register` call, so one plugin can contribute several:

```ruby
Quepid::Plugins.register(
  name: 'duckdb', types: %i[search_engine search_backend scorer judge], engine: self, quepid_api: 1,
  search_engines:  [ { id: 'duckdb', name: 'DuckDB', mapper_file: 'mappers/duckdb.js', … } ],
  search_backends: [ DuckdbSearch::Backend ],
  scorers:         [ { name: 'nDCG@20 (graded)', file: 'scorers/ndcg20.js', scale: [ 0, 1, 2, 3 ] } ],
  llm_providers:   [ { key: 'acme', name: 'Acme LLM', adapter: 'DuckdbSearch::AcmeAdapter', … } ]
)
```

| Type | Today in core | As a plugin contribution |
| --- | --- | --- |
| **Page** | — | §2.4–2.6. Available. |
| **Headless** | — | §2.7. Available. |
| **Search engine** (built: WarpSearch, o19s/quepid#1870, as the first) | `MapperBasedSearchEngine::DEFINITIONS` (Vespa, Qdrant, PostgreSQL), mapper JavaScript in `db/mapper_based_search_engines/` | `search_engines:`, entries of the same shape, `mapper_file` relative to the plugin's root. `MapperBasedSearchEngine.all` appends those of enabled plugins, so the wizard tile, endpoint form and Query Sandbox need no change. |
| **Judge** | `LlmProvider::DEFINITIONS`, each naming an `LlmJudgeAdapters` class (`OpenAi`, `Anthropic`, `Jev`) | `llm_providers:`, entries of the same shape whose `adapter` is a plugin class subclassing `LlmJudgeAdapters::Base`. `LlmProvider.all` appends them. Builds on [ADR 0001](./0001-llm-judge-provider-architecture.md)'s adapter seam. |
| **Search backend** | `HttpClientService` hands `postgres://` URLs to `PostgresSearchService` ([ADR 0010](./0010-postgresql-search-backend.md)) | `search_backends:`, classes answering `handles?(uri)` and `new(uri, credentials:).search(body)` with a `Faraday::Response`. `HttpClientService` asks them, after PostgreSQL, before treating a URL as HTTP. The proxy, background runs and the mapper wizard all go through that seam. Usually paired with a search engine preset, as PostgreSQL is. |
| **Scorer** | `Scorer` rows; the defaults seeded from `db/scorers/*.js` | `scorers:`, JavaScript files in the plugin. A rake task (`quepid:plugins:sync_scorers`) creates or updates them as communal scorers, named for the plugin; they are Quepid records, not plugin tables. Nothing is written at boot. |

Rules for the four proposed types:

- **Disabling** a plugin removes what it contributes from every list (the wizard no longer
  offers its engine, the AI judge form its provider), but does not touch records already made
  with them: a search endpoint keeps its settings, a case keeps its scorer. Where using such a
  record needs the plugin's code (a backend, a judge adapter), the error names the disabled
  plugin.
- **Security stays with Quepid's checks.** A search backend reaches other systems with users'
  credentials: it must refuse what Quepid's proxy allowlist refuses, as `PostgresSearchService`
  does. A judge adapter only shapes requests; `LlmService` still sends them.
- **Ids are namespaced:** a contributed engine id, provider key or scorer name must not collide
  with Quepid's or another plugin's; `register` raises if it does.

## 3. Example: QueryAtlas, a plugin with pages

The Python app's logic (`app/core.py`, ~260 lines) moves to a `QueryAtlas::Sampler` Ruby class;
its self-checks (`tests/test_core.py`) become Minitest tests in the gem.

- **Sidebar:** "Query Atlas", `/plugins/query_atlas`.
- **Page 1, upload:** the user uploads a CSV of queries (optional frequency column). The file is
  parsed in the request and never stored; the page shows head / torso / tail traffic shares and
  the judging budget for the chosen sample size, as the Python app does.
- **Page 2, sample:** method, size, seed and allocation; preview of the drawn queries.
- **Output:** "Create case" builds a `Case` owned by `current_user` with one `Query` per sampled
  query, and redirects to it. "Download CSV" and "Download recipe" keep the existing exports. The
  recipe is not stored in Quepid: no existing column fits it (`case_metadata` holds only per-user
  `last_viewed_at`).
- **Not in the first version:** Parquet input (the Python app reads it through DuckDB; Ruby would
  need the `duckdb` gem) and adding the sample to an existing case.

## 4. Example: the MCP server, a plugin without pages

The MCP server on branch `mcp-server-actionmcp` (o19s/quepid#1953, superseding #1847) is built
on the `actionmcp` gem, a Rails engine. It is the test of whether an endpoint-only feature fits
this contract. What it consists of today, and where each piece would go as a plugin
`quepid-mcp`:

| Piece on the branch | As a plugin |
| --- | --- |
| `gem 'actionmcp'` in `Gemfile` | a dependency of the plugin gem |
| `mount ActionMCP::Engine, at: '/mcp'` | `register(name: 'mcp', types: [ :headless ], engine: ActionMCP::Engine, quepid_api: 1)`, no label; served at `/plugins/mcp` |
| `app/mcp/` (tools, prompts, skills, `ApplicationMCPTool`) | the plugin's `app/mcp/`, loaded by its engine |
| `ApplicationGateway`: Bearer key → `ApiKey` → user, 401 when missing or locked | calls `Quepid::Plugins.user_for(request)`, which is the same lookup (§2.7) |
| `config/initializers/action_mcp.rb` (server instructions, Ahoy skip) | an initializer in the plugin's engine |
| `Try#copy_with`, the clone-tries refactor, the `Ahoy::Store#exclude?` hook | core changes; they land in core first (requirement 8), then the plugin uses them |
| **`action_mcp_sessions`, `…_session_messages`, `…_session_subscriptions` tables** | **not allowed** (requirement 3) |
| **`mcp_session_cleanup` in `config/recurring.yml`** | **no plugin hook for recurring jobs** |

```ruby
module QuepidMcp
  class Engine < ::Rails::Engine
    initializer 'quepid_mcp.register' do
      Quepid::Plugins.register(
        name: 'mcp', types: [ :headless ], description: 'MCP server for agents, authenticated with Quepid API keys.',
        engine: ActionMCP::Engine, quepid_api: 1   # no label: endpoint-only, no sidebar item
      )
    end
  end
end

class ApplicationGateway < ActionMCP::Gateway
  class ApiKeyIdentifier < ActionMCP::GatewayIdentifier
    identifier :user
    authenticates :api_key

    def resolve = Quepid::Plugins.user_for(request) || raise(Unauthorized, 'Invalid API key')
  end

  identified_by ApiKeyIdentifier
end
```

Everything fits except session storage. The branch stores MCP sessions in the database so they
work across Puma workers, and a recurring job prunes them. Under this ADR a plugin can do neither.
The only way to fit today is an in-memory session store, if `actionmcp` offers one: sessions
then live in one process, so it works only with a single Puma worker, and a restart drops every
client's session.

**So the MCP server stays in core as #1953 proposes**, and becomes a plugin only after a later ADR
lets plugins bring tables and recurring jobs (§7). Until then it is the reference for what that
ADR must cover: a gem's own migrations installed under the plugin, removed with it, and a
recurring job registered through `Quepid::Plugins`. The contract here already covers the rest of
it: registration without UI, mounting a third-party engine, API-key auth, enable/disable.

## 5. Alternatives considered

- **Drop-in directory (`plugins/<name>/` loaded by Quepid at boot), no gem.** Simpler to start,
  but it reinvents what Bundler and engines already do: dependencies, versions, load order, and
  loading from a path or a git repo. A gem with `path:` gives the same local-folder workflow.
- **`eval_gemfile 'Gemfile.plugins'` at the end of the tracked `Gemfile`.** One line, but every
  installation's plugins change the tracked `Gemfile.lock`, and the production build
  (`BUNDLE_DEPLOYMENT=1`) fails on the mismatch.
- **Plugins as separate services behind an iframe or a link.** Keeps any language (QueryAtlas
  could stay Python), but needs single sign-on, an API for every model the plugin touches, and a
  second deployment. The request is in-process access to Quepid's models.
- **Enable/disable through an environment variable** (`QUEPID_PLUGINS_DISABLED=mcp`). No table,
  but needs a restart and is invisible in the admin UI.
- **Feature flags in core.** Every optional tool still lives in this repository and its test
  suite.

## 6. Consequences

- New functionality can reach users as a plugin first, on its author's schedule. Adopting a
  proven plugin into core is an ordinary change to Quepid: the engine's code moves in, with
  `main_app.` and the `/plugins/<name>` URLs as the only plugin-specific parts to undo.
- Installing or removing a plugin needs a bundle change and a restart or image rebuild; enabling
  and disabling does not.
- Core gains one table (`plugin_settings`), the registry, the mount and sidebar loops, the admin
  page, and `main_app.` on the layout's route helpers.
- Plugins break when the models they use change. `quepid_api` catches deliberate contract changes
  only; a renamed column breaks a plugin at runtime. Plugins should run their tests against each
  Quepid release they claim to support.
- A plugin has full database access; a malicious or careless plugin can read or delete anything.
  Disabling it hides its routes but its code stays loaded. Installing one is a trust decision,
  documented as such in `docs/plugins.md`.

## 7. Open questions

- The four proposed types (§2.9): each gets its hook when the first real plugin needs it.
- Should plugins be able to add items to existing pages (a button on the case page, a tab on a
  book) rather than only a sidebar section? Not in this version.
- Per-team or per-user enabling, rather than per installation.
- Should a newly installed plugin start disabled until an administrator enables it? This ADR
  starts it enabled, since installing it was already an operator's decision.
- Plugin tables and recurring jobs: what the MCP server needs to become a plugin (§4). Needs
  its own ADR.
- Should an endpoint-only plugin be able to choose a path outside `/plugins/` (for example
  `/mcp`, where the MCP server is documented today)? Fixed for now, so plugins cannot shadow core routes.
- Admin-only plugins (mounted inside `AdminConstraint`, listed in the admin sidebar).
