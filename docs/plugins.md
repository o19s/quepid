# Plugins

A Quepid plugin is a Ruby gem containing a Rails engine. Once installed it gets its own URL
(`/plugins/<name>`), optionally an item in the left sidebar, and full use of Quepid's models:
it can read and create cases, queries, books, scorers and the rest. Plugins have no database
tables of their own.

Plugins are how new functionality reaches users quickly: built and released outside Quepid's core,
installed only where it is wanted, and adopted into core once it has proved itself. The decision
and its reasons are in [ADR 0011](adr/0011-plugins.md).

> **Plugins are trusted code.** A plugin runs inside Quepid with full access to its database.
> Install only plugins you would add to Quepid's own `Gemfile`.

## Types of plugins

A plugin contributes one or more of these. They combine: a plugin can add a page and a scorer,
or a search engine together with the backend that runs its queries.

| Type | What it adds | Quepid's extension point | Status |
| --- | --- | --- | --- |
| **Page** | A section in the left sidebar with its own pages | Engine mounted at `/plugins/<name>`, controllers on `::ApplicationController` | Available |
| **Headless** | An endpoint with no pages (an API, an MCP server, a webhook) | Rack app mounted at `/plugins/<name>`, `Quepid::Plugins.user_for` for API keys | Available |
| **Search engine** | A preset in the search endpoint wizard: request settings plus a JavaScript mapper | `MapperBasedSearchEngine::DEFINITIONS` and `db/mapper_based_search_engines/*.js` | Available |
| **Judge** | An LLM provider for AI judges: its defaults and how to talk to its API | `LlmProvider::DEFINITIONS` and an `LlmJudgeAdapters::Base` subclass | Proposed |
| **Search backend** | A non-HTTP way to run a search, picked by URL scheme (like `postgres://`) | `HttpClientService` handing a URL to a service with `handles?(uri)` / `search(body)`, as it does `PostgresSearchService` | Proposed |
| **Scorer** | Communal scorers (JavaScript) every user can pick | `Scorer` records with `communal: true`, like `db/scorers/*.js` | Proposed |

"Proposed" types need a registration hook in Quepid first; see
[ADR 0011 §2.9](adr/0011-plugins.md#29-plugin-types) and [the plan](todo/plugins.md).

## Installing a plugin

1. Copy `Gemfile.plugins.example` to `Gemfile.plugins` (git-ignored) and add the plugin:

   ```ruby
   eval_gemfile 'Gemfile'
   gem 'quepid-query_atlas', git: 'https://github.com/example/quepid-query_atlas', tag: 'v0.1.0'
   ```

   `Gemfile.plugins` loads Quepid's `Gemfile` and has its own `Gemfile.plugins.lock`, so the
   tracked `Gemfile.lock` never changes. **Start that lock as a copy of `Gemfile.lock`**
   (`cp Gemfile.lock Gemfile.plugins.lock`), and copy it again after a Quepid update changes
   `Gemfile.lock`. Without it Bundler resolves every gem afresh and can pick versions of
   Quepid's own gems that Quepid was not built with.

2. **Development (Docker):** put `BUNDLE_GEMFILE=/srv/app/Gemfile.plugins` in `.env`, then

   ```sh
   cp Gemfile.lock Gemfile.plugins.lock
   docker compose exec app env BUNDLE_GEMFILE=/srv/app/Gemfile.plugins bundle install
   docker compose up -d --no-deps app   # recreates the app container so it reads .env
   ```

   A plugin you are working on can be cloned into `plugins/` (git-ignored) and listed with
   `path: 'plugins/<repo>'`. A checkout next to Quepid works too, once the container can see it:
   mount it in a `docker-compose.override.yml` (git-ignored) and recreate the container.

   ```yaml
   services:
     app:
       volumes:
         - ../QueryAtlas:/srv/QueryAtlas   # then path: '../QueryAtlas/quepid-query_atlas'
   ```

   Symlinks out of the checkout do not resolve in the container.

3. **Production (`Dockerfile.prod`):** with `Gemfile.plugins` next to the `Dockerfile`, the image
   build rebuilds `Gemfile.plugins.lock` from `Gemfile.lock` (Quepid's gems keep their versions;
   the plugins are resolved and added), installs from it, and records `Gemfile.plugins` as the
   bundle's Gemfile. Pin plugin versions (a `tag:` or a version requirement) in
   `Gemfile.plugins`, since their lock is not kept between builds. Use `git:` or released-gem
   sources: the build installs gems before it copies the rest of the checkout, so `path:`
   plugins are not available there.

   `config/boot.rb` also prefers `Gemfile.plugins` when it exists, for commands started without
   `bundle exec`.

After any change to `Gemfile.plugins`, restart Quepid in development; in production, rebuild the
image and deploy it, since the plugins are installed into the image. Rails loads plugins at boot;
there is no install button.

## Switching plugins on and off

**Admin → Plugins** (`/admin/plugins`) lists every installed plugin: name, types, description,
vendor and repository link, gem and version, and whether it is enabled. **Disable** takes effect on the
next request, without a restart: the plugin's URLs answer 404 and it leaves the sidebar.

Disabling does not unload the plugin's code. Its initializers have run, and jobs it already
enqueued still run. To remove a plugin, take it out of `Gemfile.plugins`, then restart in
development or rebuild and deploy the image in production. Restarting the existing production
image leaves the plugin installed.

A newly installed plugin starts enabled. The switch is stored in the `plugin_settings` table;
settings of plugins that are no longer installed are listed on the same page and can be deleted.

## Writing a plugin

### Requirements

A gem is a Quepid plugin when it meets all of these. Quepid checks the first four at boot and
refuses to start, naming the plugin, if one fails.

1. It defines a Rails engine whose initializer calls `Quepid::Plugins.register` (below).
2. It declares the plugin API version it was written for: `quepid_api: 1`
   (`Quepid::Plugins::API_VERSION`).
3. It ships no migrations (no `db/migrate` in the engine) and no models with tables of their
   own. Keep state in Quepid's existing records, in files the user downloads, or in Active
   Storage.
4. Its name is unique, lowercase letters, digits and `_`, starting with a letter. It becomes the
   URL segment `/plugins/<name>`. It states its `types:`, one or more of the available types
   above, and they match what it registers: a `:page` plugin gives `label` and `icon`, a
   `:search_engine` plugin gives `search_engines`. `repository`, if given, is an http(s) URL.
5. Plugins with pages use `isolate_namespace`, so their routes, controllers, helpers and views
   cannot collide with Quepid's.
6. Page controllers inherit from `::ApplicationController`. Endpoint-only plugins authenticate
   every request with `Quepid::Plugins.user_for(request)`. No plugin route is reachable without
   one or the other.
7. It reaches Quepid records only through the scopes Quepid itself uses:
   `current_user.cases_involved_with`, `books_involved_with`, `scorers_involved_with`,
   `Case.for_user(user)`… never a bare `Case.find`. Quepid does not enforce this for you.
8. It writes through the models, with their validations and callbacks, not with raw SQL or
   `update_all`/`insert_all`. A plugin that needs a model change proposes it to Quepid.
9. Pages are server-rendered ERB using what Quepid already loads: Bootstrap, Bootstrap Icons,
   Turbo and Quepid's Stimulus controllers. A plugin's own Stimulus controllers go through
   importmap (append the engine's `app/javascript` to `config.importmap.paths` and pin them),
   not Quepid's esbuild bundle.
10. Background work uses ActiveJob; Quepid's Solid Queue worker runs it. A job that must stop
    when the plugin is disabled checks `Quepid::Plugins.enabled?('<name>')` first.
11. It has tests that run inside Quepid against each Quepid version it claims to support.

### Registering

```ruby
# lib/query_atlas/engine.rb
module QueryAtlas
  class Engine < ::Rails::Engine
    isolate_namespace QueryAtlas

    initializer 'query_atlas.register' do
      Quepid::Plugins.register(
        name:        'query_atlas',  # /plugins/query_atlas; the key for enable/disable
        types:       [ :page ],      # :page, :headless, :search_engine (see the table above)
        label:       'Query Atlas',  # sidebar tooltip, small-screen menu; pages only
        icon:        'bi-globe2',    # a Bootstrap Icons class; pages only
        description: 'Build head/torso/tail query sets from a query log.',
        vendor:      'QueryAtlas',   # optional, shown in Admin → Plugins
        repository:  'https://github.com/frutik/QueryAtlas',  # optional, linked there
        engine:      self,           # any Rack app; mounted at /plugins/<name>
        quepid_api:  1
      )
    end
  end
end
```

At boot Bundler loads the gem, the engine's initializer registers it, and Quepid's routes mount
every registered plugin at `/plugins/<name>`. Plugins with a `label` appear in the sidebar after
Quepid's own items, in the order of `Gemfile.plugins`.

### Pages

```ruby
module QueryAtlas
  class SamplesController < ::ApplicationController
    def index
      @cases = current_user.cases_involved_with.order(:case_name)
    end
  end
end
```

Inheriting `::ApplicationController` gives the page Quepid's login, `current_user`, CSRF
protection and layout with header and sidebar. In plugin views, the plugin's own routes are the
bare helpers (`root_path`, `samples_path`); Quepid's are `main_app.` (`main_app.case_core_path(kase)`).

### Endpoints without pages

Register with `types: [ :headless ]` and without `label` and `icon`, and authenticate each request with a Quepid API key
(Profile → API keys), sent as `Authorization: Bearer <key>`:

```ruby
user = Quepid::Plugins.user_for(request)   # nil: no key, unknown key or locked user → answer 401
```

### Search engines

A plugin adds case-wizard tiles with `search_engines:`, entries in the shape of
`MapperBasedSearchEngine::DEFINITIONS`, with `mapper_file` relative to the plugin's root:

```ruby
Quepid::Plugins.register(
  name: 'warpsearch', types: [ :search_engine ], engine: self, quepid_api: 1,
  search_engines: [ { id: 'warpsearch', name: 'WarpSearch', logo: 'warpsearch', api_method: 'POST',
                      proxy_requests: true, search_url: '…', query_params: '…',
                      id_field: 'id', title_field: 'title', mapper_file: 'mappers/warpsearch.js' } ]
)
```

- The engine's images: `public/images/<logo>.png` (the wizard tile) and
  `public/images/<id>-icon.png` (the endpoint picker), which Quepid serves at `/images/`, and
  `app/assets/images/<id>-icon.png` (the endpoint pages). A plugin's `public/` may hold only
  `images/`.
- Ids must not repeat Quepid's own presets or another plugin's; Quepid refuses to boot if they do,
  or if an entry has an attribute `MapperBasedSearchEngine` does not know.
- Disabling the plugin removes the tile. Endpoints already made with it keep working: each keeps
  its own copy of the mapper code.

[QuepidWarp](https://github.com/frutik/QuepidWarp) (WarpSearch, o19s/quepid#1870 as a plugin) is a complete example.
[QueryAtlas](https://github.com/frutik/QueryAtlas)'s `quepid-query_atlas/` folder (upload a query
log, sample it, create a case) is a complete page example, kept in the repository of the app it
ports.

### Testing

The test plugin in `test/plugins/quepid-dummy_plugin` is the smallest working example: one page
plugin and one endpoint-only Rack app. Quepid loads it only in the test environment;
`test/integration/plugins_test.rb` exercises it.
