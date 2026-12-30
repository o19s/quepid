# Quepid Developer Guide

This guide provides detailed instructions for developers who want to set up, run, test, and contribute to Quepid.

## Table of Contents

<!-- MarkdownTOC levels="1,2,3,4" autolink=true bracket=round -->

- [Quepid Developer Guide](#quepid-developer-guide)
	- [Table of Contents](#table-of-contents)
- [Development Setup](#development-setup)
	- [I. Setting up Quepid to do Development](#i-setting-up-quepid-to-do-development)
		- [Docker Based Setup](#docker-based-setup)
			- [1. Prerequisites](#1-prerequisites)
			- [2. Setup your environment](#2-setup-your-environment)
			- [3. Running the app](#3-running-the-app)
		- [Local Setup](#local-setup)
			- [Prerequisites](#prerequisites)
			- [Database Setup](#database-setup)
			- [Application Setup](#application-setup)
			- [Running the Application](#running-the-application)
			- [Running Tests](#running-tests)
		- [Large Sample Data for Quepid](#large-sample-data-for-quepid)
		- [Developing Jupyter notebooks](#developing-jupyter-notebooks)
	- [II. Development Log](#ii-development-log)
	- [III. Run Tests](#iii-run-tests)
		- [Minitest](#minitest)
		- [Vitest](#vitest)
			- [Property-based tests](#property-based-tests)
		- [Pre-commit hooks](#pre-commit-hooks)
		- [JS Lint](#js-lint)
		- [CSS Lint](#css-lint)
		- [Playwright E2E](#playwright-e2e)
		- [Rubocop](#rubocop)
		- [All Tests](#all-tests)
		- [Performance Testing](#performance-testing)
		- [Notebook Testing](#notebook-testing)
	- [IV. Debugging](#iv-debugging)
		- [Debugging Ruby](#debugging-ruby)
		- [Debugging JS](#debugging-js)
		- [Debugging Splainer and other NPM packages](#debugging-splainer-and-other-npm-packages)
			- [Working with Local Splainer-Search](#working-with-local-splainer-search)
	- [Convenience Scripts](#convenience-scripts)
		- [Rake](#rake)
		- [Thor](#thor)
- [Elasticsearch](#elasticsearch)
- [Dev Errata](#dev-errata)
	- [How to use a new Node module or update an existing one](#how-to-use-a-new-node-module-or-update-an-existing-one)
	- [How to update Quepid's dependencies (Ruby, Gems, Yarn, Importmap)](#how-to-update-quepids-dependencies-ruby-gems-yarn-importmap)
	- [How to use a new Ruby Gem or update an existing one](#how-to-use-a-new-ruby-gem-or-update-an-existing-one)
	- [How to test nesting Quepid under a domain](#how-to-test-nesting-quepid-under-a-domain)
	- [How to run and test a local production build](#how-to-run-and-test-a-local-production-build)
	- [How to test SSL](#how-to-test-ssl)
	- [How to test OpenID Auth](#how-to-test-openid-auth)
	- [How to use the latest unreleased version via Docker](#how-to-use-the-latest-unreleased-version-via-docker)
	- [Modifying the database](#modifying-the-database)
	- [Updating RubyGems](#updating-rubygems)
	- [How does the Frontend work?](#how-does-the-frontend-work)
		- [Partial inputs](#partial-inputs)
		- [Stimulus HTTP conventions](#stimulus-http-conventions)
		- [Error-message policies](#error-message-policies)
		- [Core event bus](#core-event-bus)
	- [Fonts](#fonts)
	- [How to develop Jupyterlite](#how-to-develop-jupyterlite)
	- [How do Personal Access Tokens work?](#how-do-personal-access-tokens-work)
- [Troubleshooting](#troubleshooting)
	- [Docker Issues](#docker-issues)
		- [Docker Container Won't Start](#docker-container-wont-start)
		- [Slow Docker Performance](#slow-docker-performance)
	- [Database Issues](#database-issues)
		- [Choosing a database adapter](#choosing-a-database-adapter)
			- [PostgreSQL](#postgresql)
			- [SQLite](#sqlite)
		- [Database Connection Errors](#database-connection-errors)
		- [Migration Errors](#migration-errors)
	- [Frontend Issues](#frontend-issues)
		- [Asset Compilation Errors](#asset-compilation-errors)
	- [Testing Issues](#testing-issues)
		- [Tests Failing Unexpectedly](#tests-failing-unexpectedly)
- [QA](#qa)
	- [Seed Data](#seed-data)

<!-- /MarkdownTOC -->


# Development Setup

## I. Setting up Quepid to do Development

Historically Quepid development has REQUIRED Docker, which avoids having to deal with installing dependencies like Ruby and MySQL. However, we recently made some tweaks so you can do development without using Docker, which may fit some folks much better.

Quepid supports **MySQL**, **PostgreSQL**, and **SQLite**. MySQL is the default for development and test. In production, SQLite is the default when `DATABASE_URL` is unset; set `DATABASE_URL` to use MySQL or PostgreSQL. For development and test, choose an adapter with `DB_ADAPTER=mysql2`, `DB_ADAPTER=postgresql`, or `DB_ADAPTER=sqlite3` in `.env` or your shell environment. See [Choosing a database adapter](#choosing-a-database-adapter) below.

### Docker Based Setup

Gives you preset up Ollama and a simple model for LLM as Judge testing.
Gives you a preset up proxy for http and https testing.

#### 1. Prerequisites

Make sure you have installed Docker.

#### 2. Setup your environment

Open up a local terminal.

Run the Bash based setup script to setup your Docker images:

```bash
bin/setup_docker
```

It builds the images, installs dependencies, builds the frontend, and creates, migrates and seeds the database with the sample data. It does not start the server. Re-running it starts from scratch: it deletes all development data, including the database volumes, a running dev server and the `bin/ui_diff_up` baseline.

#### 3. Running the app

Now fire up Quepid locally at http://localhost:3000 (or the port set by `APP_PORT`):

```bash
bin/docker server
```

The server runs in the `quepid_app` container (the `app` service in `docker-compose.yml`). `bin/docker server` starts it and attaches your terminal: logs stream there, `binding.irb` / `debugger` breakpoints take input there, and Ctrl-C stops the server while the databases and other services keep running. Ctrl-P Ctrl-Q detaches and leaves it running; `bin/docker daemon` starts it in the background, and running `bin/docker server` again re-attaches.

It can take up to a minute for the server to respond as it compiles all the front end assets on the first call.

Restart the running app container after adding an autoload directory or changing
initializers. Background workers retain their boot-time configuration and autoload
paths even when the web process reloads code.

We've created a helper script to run and manage the app through docker that wraps around the `docker-compose` command. You will need Ruby installed.
You can still use `docker compose` directly, but for the basic stuff you can use the following:

* Start the app: `bin/docker server` or `bin/docker s`
* Connect to the app container with bash: `bin/docker bash` or `bin/docker b`
* Connect to the Rails console: `bin/docker console` or `bin/docker c`
* Run any command: `bin/docker run [COMMAND]` or `bin/docker r [COMMAND]`
* Run dev mode as daemon: `bin/docker daemon` or `bin/docker q`
* Destroy the Docker env: `bin/docker destroy` or `bin/docker d`
* Run front end unit tests: `bin/docker r rails test:vitest` (Vitest) or `bin/docker r rails test:frontend` (Vitest + linters)
* Run back end unit tests: `bin/docker r rails test`

### Local Setup

This approach lets you run Quepid directly on your machine without Docker. It provides a more native development experience but requires setting up dependencies manually.  It may be faster to work with!

#### Prerequisites

1. **Ruby**: Check `.ruby-version` for the current version of Ruby.  We track the latest releases.  We recommend using a version manager like [rbenv](https://github.com/rbenv/rbenv) or [RVM](https://rvm.io/).

2. **Node.js**: Install Node.js 26.x (see `.nvmrc`), as required by `package.json` (`>=26 <27`).

3. **Yarn**: Install Yarn package manager.

4. **Database**: For development and test, Quepid defaults to MySQL - install MySQL 8.0+. If you'd rather avoid running a database server locally, set `DB_ADAPTER=sqlite3` in your `.env` file instead - the `sqlite3` gem is enough, no separate install needed. For PostgreSQL, set `DB_ADAPTER=postgresql` and install PostgreSQL 14+, or run just the `postgres` container.

#### Database Setup

With the default MySQL adapter, start up MySQL however you like first (some folks set up just the `mysql` container with `docker compose up -d mysql` and run everything else locally).

If you set `DB_ADAPTER=sqlite3`, there's nothing to start up separately - `bin/setup` (below) creates `storage/development.sqlite3` for you.

For `DB_ADAPTER=postgresql`, `docker compose up -d postgres` gives you a server on port 35432.


#### Application Setup

1. Install Ruby dependencies:

```bash
bundle install
```

2. Set up the application:

```bash
bin/setup
```

With the default MySQL adapter, we assume a `root` database user with the password `password`.  If your password is different you will need to edit the `.env` file created after running the setup steps.

This will install node and yarn, set up the database, run migrations, and seed initial data and then start Rails.

#### Running the Application

Start the development server:

```bash
bin/dev
```

This will start the Rails server, asset compilation, and any other required processes. Visit http://localhost:3000 to access Quepid.

#### Running Tests

Run the test suite:

```bash
bin/rails test                # Run backend tests
bin/rails test:vitest         # Vitest (test/javascript/)
bin/rails test:frontend       # Vitest + linters
bundle exec rubocop           # Run Ruby linter
```

As you read through the rest of this guide, just ignore the `bin/docker r` part of the commands! Feedback welcome 🙏.

### Large Sample Data for Quepid
If you want to create some cases that have 100's and 1000's of queries, then do:

```bash
 bin/docker r thor sample_data:large_data
```

or

```bash
 thor sample_data:large_data
```

Solr requests are retried with backoff when the remote Solr is slow or returns 5xx/429.

This is useful for stress testing Quepid! Especially the front end application!

### Developing Jupyter notebooks

Jupyter notebooks and the Jupyterlite ecosystem are maintained in https://github.com/o19s/quepid-jupyterlite.

To run the Jupyter notebooks for development, you need to run:

```bash
bin/setup_jupyterlite_docker
```

or

```bash
bin/setup_jupyterlite
```

## II. Development Log

While running the app under foreman, you'll only see a request log, for more detailed logging run the following:

```bash
tail -f log/development.log
```

## III. Run Tests

### Minitest

These tests run the tests from the Rails side (mainly API controllers, and models):

```bash
bin/docker r rails test
```

Run a single test file via:

```bash
bin/docker r rails test test/models/user_test.rb
```

Or even a single test in a test file by passing in the line number!

```bash
bin/docker r rails test test/models/user_test.rb:33
```

If you need to reset your test database setup then run:

```bash
bin/docker r bin/rake db:drop RAILS_ENV=test
bin/docker r bin/rake db:create RAILS_ENV=test
```

View the logs generated during testing set `config.log_level = :debug` in `test.rb`
and then tail the log file via:

```bash
tail -f log/test.log
```

### Vitest

See [`docs/js_tooling.md`](docs/js_tooling.md) for the canonical JavaScript tooling scope, commands, import rules, and Vitest PR policy. The quick entry points are:

```bash
bin/docker r yarn test:unit          # Vitest
bin/docker r rails test:vitest       # same as yarn test:unit
```

#### Property-based tests

Property tests (fast-check, `test/javascript/utils/*_properties.test.js`) complement example specs for pure `utils/` and `api/` logic with a clear invariant: round trips, aggregations, payload builders, ordering and concurrency helpers. When you add or materially change such a module, consider whether a property fits; when you fix a bug found by one, pin the shrunk counterexample as an example test. Always confirm a new property fails when you deliberately break the code. See [`docs/js_tooling.md` — Property-based tests](docs/js_tooling.md#property-based-tests-fast-check) for conventions.

On the Ruby side there is no property-testing gem. For importer/exporter pairs, prefer a shared fixture that both the Minitest suite and the Vitest suite read (the CSV contract in `test/fixtures/files/csv_round_trip_cases.json` is the model) over randomized Ruby tests.

### Pre-commit hooks

Git commits run RuboCop (Ruby), ESLint on the `app/javascript/` tree, and Prettier on `app/javascript/`, `test/javascript/`, `test/playwright/` and `scripts/`, plus Stylelint and Prettier on `app/assets/stylesheets/` — via a version-controlled hook in `.githooks/pre-commit`. No extra tooling is required beyond what the project already uses (Bundler/RuboCop and Yarn).

Hooks prefer Docker when it is available. RuboCop reuses the running app container
that mounts the current checkout at `/srv/app` (including one started by
`bin/docker s` / `q`), so comparison servers for other worktrees do not make the
selection ambiguous. With no running app container, it falls back to `bin/docker r`; the JS hooks
also use `bin/docker r`. The CSS hook (`stylelint-staged`) runs on the host.

Enable hooks:

```bash
bin/install-git-hooks
```

`bin/setup` and `bin/setup_docker` call `bin/install-git-hooks` automatically.

Run the hook manually against staged files:

```bash
.githooks/pre-commit
```

Run linters directly:

```bash
bin/pre-commit-rubocop path/to/file.rb
bin/eslint-staged path/to/app/javascript/file.js
bin/prettier-staged path/to/app/javascript/file.js
```

### JS Lint

The detailed JavaScript lint and formatting scope is maintained in [`docs/js_tooling.md`](docs/js_tooling.md). The quick entry points are:

```bash
bin/docker r yarn lint:js
bin/docker r yarn format:js:check    # Prettier check — app/javascript/, test/javascript/, test/playwright/, scripts/; or yarn format:js to fix
bin/docker r rails test:eslint       # ESLint + Prettier + Playwright tsc (CI-style)
```

Git commits can run linters on staged JS via [pre-commit](https://pre-commit.com):

```bash
pip install pre-commit   # or: pipx install pre-commit
pre-commit install
```

The hook lints scoped files under `app/javascript` (ESLint on `app/javascript`; Prettier on `app/javascript`, `test/javascript`, `test/playwright` and `scripts`). Lint/format scope is in `config/javascript_lint_scope.mjs` and [`docs/js_tooling.md`](docs/js_tooling.md). Requires `yarn install` on the host so `node_modules` exists. Re-run `pre-commit install` after cloning or pulling hook changes.

### CSS Lint

To lint first-party stylesheets in `app/assets/stylesheets`:

```bash
bin/docker r yarn lint:css
bin/docker r yarn format:css:check   # Prettier; yarn format:css to fix
bin/docker r yarn fix:css            # stylelint --fix, then Prettier — fixes both in one pass
# or both at once
bin/docker r rails test:stylelint
```

Configuration lives in `.stylelintrc.json` (extends `stylelint-config-standard` with pragmatic overrides for legacy Quepid CSS). Built bundles under `app/assets/builds/` and vendored CSS are ignored (see `.stylelintignore`).

Both `.githooks/pre-commit` and the pre-commit.com config (`pre-commit install`) lint staged CSS: the `stylelint-staged` hook runs Stylelint and the Prettier check on `app/assets/stylesheets/*.css`. Requires `yarn install` so `node_modules/stylelint` and `node_modules/prettier` exist.

### Playwright E2E

Golden-path and visual-regression tests against a running app, under `test/playwright/`. These hit real HTTP and a real browser, so the app must already be up (`bin/docker s`) before running them.

```bash
docker compose exec app yarn test:e2e             # run the suite
docker compose exec app yarn test:e2e:ui          # Playwright's interactive UI runner
docker compose exec app yarn test:e2e:update-baselines   # regenerate baseline screenshots
```

The Playwright browser isn't part of `node_modules` or the app image. `bin/setup_docker` installs Chromium into the `playwright-browsers` Docker volume, which keeps it across container rebuilds; reinstall it only after `@playwright/test`'s version changes:

```bash
docker compose exec app npx playwright install chromium
```

Environment variables (all optional, sensible defaults baked in):

* `QUEPID_BASE_URL` — defaults to `http://localhost:3000` when run inside the app container, or `http://localhost:${APP_PORT:-3000}` from the host (see `test/playwright/env.ts`). Override for a different host/port. With `RAILS_RELATIVE_URL_ROOT`, include the subpath (e.g. `http://localhost:3000/quepid-app`); `test/playwright/env.ts` normalizes a trailing slash so relative `page.goto()` paths resolve under the mount.
* `QUEPID_E2E_EMAIL` / `QUEPID_E2E_PASSWORD` — sign-in credentials used by `auth.setup.ts`, default to the same sandbox login CLAUDE.md documents for the Playwright MCP flow (`quepid+realisticactivity@o19s.com` / `password`). The resulting session is cached at `test/playwright/.auth/user.json` (gitignored).
* `QUEPID_E2E_CASE_ID` — the case ID the suite navigates to for all case-page specs, defaults to `RICH_CASE_FIXTURE_ID` in `test/playwright/case_helpers.ts` (`"E2E Static Fixture (10s of Queries)"` in the shared dev DB — a clone of case 6 whose try uses a `static` search endpoint, so results are deterministic; `bin/docker r thor sample_data:e2e_fixture` creates it, and `sample_data` runs it too; it forces id 219 and skips if that id already exists). **Must be a case with queries** — if your seed data's case has none, the shared `gotoCase()` helper times out waiting for the query list to render, and every case-page spec fails. Override with an ID from your own seed data if it differs, e.g. `QUEPID_E2E_CASE_ID=1`. Note that case IDs in the shared dev DB aren't a fixed fixture — they're just whatever row currently holds that ID, which can drift as the DB is reseeded or mutated over time (e.g. id `1` has been both `"10s of Queries"` and, later, a near-empty `"SOLR CASE"`). If you're regenerating baselines to visually diff against previously committed ones, confirm via `docker compose exec app bundle exec rails runner "puts Case.find(<id>).case_name"` that the ID still resolves to the case you expect before trusting the diff.

Structure:

* Core smoke and narrow-viewport specs — golden-path interaction screenshots (`toHaveScreenshot`) across modals, dropdowns, and the wizard, at desktop and narrow viewports.
* `share_case.spec.ts` — permanent regression coverage for case sharing: the Stimulus `share-case-core` modal on the core toolbar (incl. the judgements-modal bridge into it) and the Rails cases-index/teams share modal. Mixes `toHaveScreenshot()` baselines with plain behavioral assertions (share/unshare click flow, success alerts) that don't depend on any before/after phase.
* `stimulus_pages.spec.ts` — smoke and interaction tests for Stimulus pages (cases import modal redirect, bulk judgement save via routed API, mapper wizard) on the `application` layout.
* `popover_visibility.spec.ts` — computed-style assertions catching invisible-but-present popovers (see the BS5-on-`core` traps documented in CLAUDE.md).
* `modal_a11y.spec.ts` — axe accessibility smoke test on a modal.
* `case_header_typography.spec.ts` — a non-screenshot, computed-style assertion.

Baseline screenshots live under `test/playwright/baselines/` and **are checked into git** (unlike runtime output, which is gitignored: `test/playwright/test-results/` from `--config`, and repo-root `/test-results` from Playwright’s default when the config is omitted) — a missing baseline fails its test with "no baseline found" rather than silently passing. When you add a new `toHaveScreenshot()` call or intentionally change a screen's appearance, run `test:e2e:update-baselines` and `git add` the resulting PNGs.

Tests run serially (`workers: 1`, `fullyParallel: false` in `playwright.config.ts`) because they share case state in the database (whichever adapter the dev server is running against) and a single authenticated session — don't assume they're safe to parallelize without addressing that first.

**Clean up anything a spec creates in the shared dev DB.** Because the suite runs against real shared state rather than a fixture DB, any row a test creates (a user, a team, a case) outlives that single run and every later run adds another one — unlike case/session state, there's no reset between runs. If your spec creates a persistent row, delete it in a `test.afterAll` (see `teams.spec.ts`'s or `signup.spec.ts`'s for the pattern). Restore state a test changes on an existing row (sharing, ratings) in `test.afterEach`, not in the test's last lines, which a failure skips.

**Screenshot only what the static fixture controls.** A `toHaveScreenshot()` must not capture account-wide data that other specs or manual sessions change: header "recent cases/books" dropdowns, the cases index, live-search results. Assert those surfaces behaviorally instead, and stub a catalog (`page.route`) when a test needs a specific empty/non-empty precondition.

For ad-hoc screenshots, the comparison viewer, and branch-specific capture history,
see [Screenshot capture and diffing](docs/screenshot_review.md).

### Large-case memory and load benchmark

For changes to how the case page searches, scores or publishes results, run
`yarn test:perf` in the server container. It creates a disposable case with
`PERF_QUERIES` queries (default 400; try 5000) on a JSONP Solr endpoint at an
unresolvable host, serves generated responses shaped like a real `large_data`
response (`test/playwright/large_case_replay.ts`), and reports load time, peak and
retained heap, script time and, up to 1000 queries, how many splainer explain
trees exist while every query is collapsed. Each run writes its numbers to
`tmp/perf/` with the git SHA. Budgets are soft assertions. `PERF_PROFILE=1` adds
the hottest functions by CPU self time, and `PERF_BREAKDOWN=1` the biggest
retainers of string memory. The peak heap includes garbage not yet collected, so
a page that makes more garbage can peak higher while holding no more data.
`PERF_LIVE_PEAK=1` forces a GC before each sample to measure held data only; its
extra GCs slow the load, so don't compare its timings. Timings vary between
machines, so compare the medians of interleaved before/after runs on one machine.

### Routine visual regression checks

For CSS/layout changes, run `yarn test:visual` inside the existing server container
(`docker compose exec app`, or `docker exec <actual-server-name>` for a wrapper-started
server). This focused suite compares 20 representative desktop/narrow captures
using native Playwright/Pixelmatch; the full behavioral E2E suite remains separate.
The screenshot viewer retains dated manual-testing evidence and is not this gate.

The suite uses the existing static-search case selected by `QUEPID_E2E_CASE_ID`,
blocks external browser requests, and exercises forms without submitting writes.
It never changes wizard completion, ratings, teams or case contents; background
score PUTs are fulfilled locally while the browser still calculates real scores. The selected
case must retain the static snapshot and expected queries; an unavailable/drifted
fixture is a setup failure, not permission to accept different baselines. Run in
the same container/browser environment as baseline generation. Real external
search and persistence remain covered separately.

Inspect failures in Playwright's HTML report at
`test/playwright/test-results/visual-report/index.html` (host-mounted, gitignored).
Run `yarn test:visual:report` on the host to serve it; if the host Node version is
outside the package engine range, use
`node node_modules/@playwright/test/cli.js show-report test/playwright/test-results/visual-report`. Review expected/actual/diff images. For an intentional change,
run `yarn test:visual:update --grep '<affected test>'`, inspect every resulting PNG
change, then rerun `yarn test:visual`. Update only the affected tests; do not accept
an unexplained failure by increasing tolerance or masking the affected UI. The
suite allows at most 100 changed pixels per image, disables animations and hides
carets; result content, scores and alerts remain visible.

When changing this suite, run it twice unchanged and temporarily introduce a
visible CSS regression to confirm comparison fails. Restore the CSS and rebuild
before the final passing run. Add states for observed regression risk rather than
turning the historical screenshot inventory into a continual recapture queue.

### Combined lint check

Run `rails tidy` in the existing server container to check ESLint/Prettier,
Stylelint and RuboCop without modifying files. Ruby checks cover application
source directories; generated scratch files under `tmp` are excluded.

### Rubocop

To check the Ruby syntax:

```bash
bin/docker r bundle exec rubocop
```

Rubocop can often autocorrect many of the lint issues it runs into via `--autocorrect-all`:

```bash
bin/docker r bundle exec rubocop --autocorrect-all
```

If there is a new "Cop" as they call their rules that we don't like, you can add it to the `./rubocop.yml` file.

### All Tests

If you want to run all of the tests in one go (before you commit and push for example), just run these two commands:

```bash
bin/docker r rails test
bin/docker r rails test:vitest
bin/docker r rails test:frontend
```

For some reason we can't run both with one command, _though we should be able to!_.

### Performance Testing

If you want to create a LOT of queries for a user for testing, then run

```bash
bin/docker r thor sample_data:large_data
```

You will have two users, `quepid+100sOfQueries@o19s.com` and `quepid+1000sOfQueries@o19s.com` to test with.

### Notebook Testing

If you want to test the Jupyterlite notebooks, or work with a "real" case and book, then run

```bash
bin/docker r thor sample_data:haystack_party
```

You will have lots of user data from the Haystack rating party book and case to work with. This data is sourced from the public case https://go.quepidapp.com/case/6789/try/12?sort=default and https://go.quepidapp.com/books/25

## IV. Debugging

### Debugging Ruby

Debugging ruby usually depends on the situation, the simplest way is to print out the object to the STDOUT:

```ruby
puts object         # Prints out the .to_s method of the object
puts object.inspect # Inspects the object and prints it out (includes the attributes)
pp object           # Pretty Prints the inspected object (like .inspect but better)
```

In the Rails application you can use the logger for the output:

```ruby
Rails.logger object.inspect
```

If that's not enough and you want to run a debugger, the `debug` gem is included for that.
See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem.

Also, we have the `derailed` gem available which helps you understand memory issues.

```bash
bin/docker r bundle exec derailed bundle:mem
```

### Debugging JS

While running the application, you can debug the JavaScript using your favorite tool, the way you've always done it.

The core case bundles (`core_case.js`) and the other entries under `app/assets/builds/` are built by esbuild with source maps, so browser dev tools show the original files under `app/javascript/`. With `bin/docker s`, Foreman keeps the bundles rebuilt as you save (see `Procfile.dev`); hard-refresh the page to pick up changes. Run `yarn build:core` only if the watchers are not running.

Pages that use the importmap (`application.js`) load `app/javascript/` modules unbundled.

### Debugging Splainer and other NPM packages

`docker-compose.override.yml.example` can be copied to `docker-compose.override.yml` and use it to override environment variables or work with a local copy of the splainer-search JS library during development defined in `docker-compose.yml`. Example is included. Just update the path to `splainer-search` with your local checkout! https://docs.docker.com/compose/extends/

#### Working with Local Splainer-Search

When developing Quepid alongside changes to `splainer-search`, you can mount your local splainer-search files into the Docker container. Here's how:

1. **Set up the override file**: Create or edit `docker-compose.override.yml` to mount your local splainer-search files:

2. **Restart Docker containers**: After creating or modifying `docker-compose.override.yml`:

   ```bash
   bin/docker s
   ```

3. **After splainer changes**: **splainer-search 3.x** is installed under **`node_modules/splainer-search`** and pulled into the core case bundle (**`core_case.js`**) via **`app/javascript/utils/splainer_search_runtime.js`**.

   With **`bin/docker s`**, Foreman rebuilds the core bundles when you save; **hard-refresh** the case page.

   Manual rebuild only if watchers are not running:

   ```bash
   bin/docker r yarn build:core
   ```

   Then refresh your browser to see the changes.

4. **Why bundles work this way**
   - Splainer-search ESM modules are inlined into **`app/assets/builds/core_case.js`** at build time, not runtime.
   - Linked core stylesheets (currently `json-explorer`) are copied into **`app/assets/builds/`** by **`yarn build:css`** (`build_css.js` → `copyLinkedStylesheets()`), not by **`build:core`**
   - With **`bin/docker s`**, Foreman watches the import graph (including **`node_modules/splainer-search`**) and keeps **`core_case.js`** in sync. Save edits and hard-refresh. Run **`yarn build:core`** only if watchers are not running.


## Convenience Scripts

This application has two ways of running scripts: `rake` & `thor`.

Additionally, there are some Docker-specific convenience scripts in the `bin/` directory:

- `bin/docker` - Wrapper for common Docker Compose operations (see `bin/docker` for usage)
- `bin/setup_docker` - Initial Docker environment setup
- `bin/ci` - Runs the local CI steps in `config/ci.rb` (style, security audits, tests); GitHub Actions mirrors them
- `bin/cleanup_branches.sh` - Deletes stale branches on GitHub after asking for confirmation: branches whose pull request is merged or closed and whose last commit is over 90 days old (`--days N` to change), and Renovate branches with no open pull request. It never deletes the default branch, branches with an open pull request, or branches that never had one (those are listed for review). A deleted branch can be brought back from its closed PR's "Restore branch" button. Needs the GitHub CLI (`gh`), logged in; run with `--dry-run` first

Rake is great for simple tasks that depend on the application environment, and default tasks that come by default with Rails.

Whereas Thor is a more powerful tool for writing scripts that take in args much more nicely than Rake.

### Rake

To see what rake tasks are available run:

```bash
bin/docker r bin/rake -T
```

**Note**: the use of `bin/rake` makes sure that the version of `rake` that is running is the one locked to the app's `Gemfile.lock` (to avoid conflicts with other versions that might be installed on your system). This is equivalent of `bundle exec rake`.

Common rake tasks that you might use:

```bash
# db
bin/docker r bin/rake db:create
bin/docker r bin/rake db:drop
bin/docker r bin/rake db:migrate
bin/docker r bin/rake db:rollback
bin/docker r bin/rake db:schema:load
bin/docker r bin/rake db:seed
bin/docker r bin/rake db:setup

# show routes
bin/docker r bin/rails routes

# tests
bin/docker r rails test
bin/docker r rails test:vitest
bin/docker r rails test:frontend
bin/docker r rails test:eslint
bin/docker r bin/rake test:stylelint
```

### Thor

To see available tasks:

```bash
bin/docker r thor list
```

Additional documentation is in [Operating Documentation](docs/operating_documentation.md#scripting-users-cases-ratings).

# Elasticsearch

You will need to configure Elasticsearch to accept requests from the browser using [CORS](http://en.wikipedia.org/wiki/Cross-origin_resource_sharing). To enable CORS, add the following to elasticsearch's config file. Usually, this file is located near the elasticsearch executable at `config/elasticsearch.yml`.

```yaml
http.cors:
  enabled: true
  allow-origin: /https?:\/\/localhost(:[0-9]+)?/
```

See more details on the wiki at https://github.com/o19s/quepid/wiki/Troubleshooting-Elasticsearch-and-Quepid

# Dev Errata

## How to use a new Node module or update an existing one

Typically you would simply do:

```bash
bin/docker r yarn add foobar
```

or

```bash
bin/docker r yarn upgrade foobar
```

which will install/upgrade the Node module, and then save that dependency to `package.json`.

Then check in the updated `package.json` and `yarn.lock` files.

Use `bin/docker r yarn outdated` to see what packages you can update!!!!

## How to update Quepid's dependencies (Ruby, Gems, Yarn, Importmap)

Rough checklist for a general dependency-update pass:

1. Bump the Ruby version in `.ruby-version`, `Gemfile`, `.circleci/config.yml`, `Dockerfile.dev`, and `Dockerfile.prod`, then rebuild: `bin/setup_docker` and `bin/docker s`.
2. Update Ruby gems: `bin/docker r bundle outdated --groups`, then `bin/docker r bundle update <gem>` for what's behind.
3. Update yarn packages: `bin/docker r yarn outdated`, then `bin/docker r yarn upgrade <package>`.
4. Update importmap-pinned JS packages: `bin/docker r bundle exec bin/importmap outdated`, then `bin/docker r bundle exec bin/importmap update`.
5. Sanity-check in a browser (e.g. via Playwright MCP): sign in, check the console for new errors, and exercise anything visibly affected by the bump before committing.
6. If `renovate.json`'s grouping/custom-manager rules for these dependencies (Ruby version, Rails packages, Docker Node/Yarn ARGs) no longer match, update it too, so future bumps keep arriving as sane grouped PRs.

## How to use a new Ruby Gem or update an existing one

Typically you would simply do:

```bash
bin/docker r bundle add foobar
```

which will install the new Gem, and then save that dependency to `Gemfile`.

You can also upgrade a gem that doesn't have a specific version in `Gemfile` via:

```bash
bin/docker r bundle update foobar
```

You can remove a gem via:

```bash
bin/docker r bundle remove foobar
```

Then check in the updated `Gemfile` and `Gemfile.lock` files. For good measure
run the `bin/setup_docker`.

To understand if you have gems that are out of date run:

```bash
bin/docker r bundle outdated --groups
```

## How to test nesting Quepid under a domain

Uncomment in `docker-compose.yml` the setting `- RAILS_RELATIVE_URL_ROOT=/quepid-app` and then open http://localhost:3000/quepid-app.

## How to run and test a local production build

These steps should get you up and running locally with a production build (versus the developer build)
of Quepid.

1. Make the desired changes to the code

2. From the root dir in the project run the following to build a new docker image:
```bash
docker build -t o19s/quepid -f Dockerfile.prod .
```
This could error on first run. Try again if that happens

3. Tag a new version of your image.
   You can either hard code your version or use a sys var for it (like QUEPID_VERSION=10.0.0) or if you prefer use 'latest'
```bash
docker tag o19s/quepid o19s/quepid:$QUEPID_VERSION
```

4. Bring up the mysql container
```bash
docker compose up -d mysql
```

5. Run the initialization scripts. This can take a few seconds
```bash
docker compose run --rm app bin/rake db:setup
```

6. Update your docker-compose.prod.yml file to use your image by updating the image version in the app
```yaml
image: o19s/quepid:10.0.0
```

7. Start up the app either as a Daemon (-d) or as an active container
```bash
docker compose up [-d]
```

8. You should be able to access the app through [http://localhost](http://localhost)

## How to test SSL

There's a directory `.ssl` that contains they key and cert files used for SSL. This is a self signed generated certificate for use in development ONLY!

The key/cert were generated using the following command:

```bash
openssl req -new -newkey rsa:2048 -sha1 -days 365 -nodes -x509 -keyout .ssl/localhost.key -out .ssl/localhost.crt
```

**PS:** It is not necessary to do that again.

The `docker-compose.yml` file contains an nginx reverse proxy that uses these certificates. You can access Quepid at https://localhost or http://localhost. (Quepid will still be available over http on port 80.)

## How to test OpenID Auth

Quepid supports OpenID Connect (OIDC) authentication. To test this functionality in development:

1. **Setup a Hosts entry**
   There is a redirect to http://keycloak that we need to support.
   Edit `/etc/hosts` and add:
   ```
   # Needed by Quepid to make http://keycloak work everywhere!
   127.0.0.1       keycloak
   ```

2. **Configure the Keycloak Identity Provider**:

   The development environment includes a Keycloak container set up in the `docker-compose.yml` file. When running the development environment with Docker, Keycloak will be available at http://localhost:9080.

   - Default admin credentials:
     - Username: `admin`
     - Password: `password`

The below steps are only if you want to customize the setup, and for basic testing you can skip.

3. **Configure Quepid for OIDC**:

   Set the following environment variables in your `.env` file or `docker-compose.override.yml`:

   ```env
   OPENID_CONNECT_ENABLED=true
   OPENID_CONNECT_ISSUER=http://localhost:9080/realms/quepid
   OPENID_CONNECT_DISCOVERY_ENDPOINT=/.well-known/openid-configuration
   OPENID_CONNECT_CLIENT_ID=quepid
   OPENID_CONNECT_CLIENT_SECRET=your_client_secret
   ```

4. **Set up a Realm and Client in Keycloak**:

   - Log in to the Keycloak Admin console
   - Create a new realm named `quepid` (or use an existing one)
   - Create a new client with:
     - Client ID: `quepid`
     - Client Protocol: `openid-connect`
     - Access Type: `confidential`
     - Valid Redirect URIs: `http://localhost:3000/*` and `http://localhost/*`
   - Get the client secret from the Credentials tab and update your configuration

4. **Create Test Users**:

   - In the Keycloak Admin console, go to Users
   - Add users with email addresses and passwords
   - Assign appropriate roles

5. **Test the Integration**:

   Restart Quepid and you should see an "OpenID Connect" button on the login page.
   When clicked, it will redirect you to the Keycloak login page.

For production deployments, you would typically configure Quepid to use your organization's existing OIDC provider (like Okta, Auth0, Azure AD, etc.) rather than Keycloak.

## How to use the latest unreleased version via Docker

There is a nightly build of the latest Quepid pushed to DockerHub, just use the tag `quepid:nightly`.

## Modifying the database

Here is an example of generating a migration:

```bash
bin/docker r bundle exec bin/rails g migration FixCuratorVariablesTriesForeignKeyName
```

Followed by `bin/docker r bundle exec rake db:migrate`

You should also update the schema annotation data by running `bin/docker r bundle exec annotations`
when you change the schema.

You can rebuild the [ERD](docs/images/erd.png) (embedded in the [Data Mapping](docs/data_mapping.md) doc) via
`bin/docker r bundle exec rake erd:image`

## Updating RubyGems

Modify the file `Gemfile` and then run:

```bash
bin/docker r bundle install
```

You will see a updated `Gemfile.lock`, go ahead and check it and `Gemfile` into Git.

## How does the Frontend work?

The core interactive application is Rails + Stimulus with a module-owned case runtime. **`splainer-search`** is **`3.x` from npm** (see root `package.json`).
The **`core`** UI loads a built **`core.css`** bundle: npm **Bootstrap 5** plus Quepid sheets (`core-additions.css`, **`core-overrides.css`**, and screen CSS), wired in **`build_css.js`** (`buildCoreCSS()`). The historical **`bootstrap3-add.css`** navbar slice has been consolidated into **`core-overrides.css`**.

For the rest of Quepid, we use Bootstrap 5 via npm; the application layout loads it through `app/javascript/application.js` (importmap). Assets use **Propshaft** and **jsbundling-rails** (esbuild for the core bundle and CSS).

### Partial inputs

Declare strict locals (`<%# locals: (form:) %>`) in new or substantially changed
ERB partials, and pass their inputs explicitly from each caller. When changing an
existing partial for another task, also replace its instance-variable dependencies
and temporary state with locals, updating all callers while preserving behavior.

### Stimulus HTTP conventions

These apply to all client code: Rails pages and the case page alike. ESLint enforces the first two.

- **JSON goes through the `api/json` verb helpers** (importmap: `api/json`):

  | Call | Use for |
  | --- | --- |
  | `getJson(url, options)` | reads |
  | `postJson(url, body, options)`, `putJson(...)`, `patchJson(...)` | writes with a JSON body |
  | `deleteJson(url, body?, options)` | deletes (a body is rare: rating resets) |
  | `requestJsonResponse(url, { method, json, ...options })` | only when the caller needs the response status (e.g. a 204 branch) |

  Each helper resolves to the parsed body (`null` for 204/empty), sends `Accept`/`Content-Type` and the CSRF token, and rejects with an `HttpError` (`status`, parsed `data`) on any non-2xx response, so callers never check `response.ok`. `options` is the usual `fetch` init (`headers`, `signal`); never pass `method`, pick the helper for the verb.
- **Non-JSON responses** (CSV/blob downloads) use `apiFetch` from `api/fetch`, which adds the CSRF header. Nothing outside `app/javascript/api/` calls the global `fetch`.
- **Persisted UI fragments** may use Rails HTML endpoints alongside JSON APIs. Use Turbo Frames when their navigation/refresh contract fits, or `apiFetch` with an `Accept` of `text/vnd.turbo-stream.html` and `Turbo.renderStreamMessage` for targeted updates outside a Frame (annotations). Rails owns markup; keep browser stores and modal instances outside replaced content.
- **No injected transports.** Runtimes and controllers import the helpers directly. Specs stub `fetch` (`vi.stubGlobal("fetch", ...)`) or `vi.mock("api/json")` / `vi.mock("api/fetch")`.
- **Server owns URLs.** Emit concrete URLs with Rails path helpers as `data-*-url-value` attributes, or use `this.formTarget.action` for forms (`import_case_controller.js`). Never hardcode `/` or absolute site-root paths.
- **API-client modules in `utils/`** (`case_runtime`, `settings_runtime`, `ratings_store`, `query_lifecycle`, …) own their REST paths in one place each, like an SDK. Controllers do not build API paths.
- **Ids known only in the browser use a URL template.** Emit the path helper with a named placeholder id as `data-<controller>-<action>-url-template-value` on the controller that owns the rows, e.g. `api_case_query_path(@case, "__QUERY_ID__")`. The controller fills it in with `replaceAll("__QUERY_ID__", id)`; ids the server knows are filled in by the server, not left as placeholders. There is no generic client-side URL-template helper.
- **Form submits** (e.g. `confirm_delete_controller.js`) send `authenticity_token` instead of the header.
- **REST vs HTML routes.** JSON under `/api/...` is the REST surface ([OpenAPI](/api/docs)). Some Stimulus controllers hit **HTML JSON endpoints** instead (bulk judge, mapper wizard); the same helpers apply.
- **Subpath deployments.** Layouts set `data-quepid-root-url` on `<body>` via `quepid_root_url`. Use `getQuepidRootUrl()` from `utils/quepid_root` only when navigation cannot be a server-rendered URL (e.g. redirect after import).

### Error-message policies

Explicitly choose an error policy at each
boundary: contextual server errors via `serverMessage`, unknown rejection
shapes via `errorMessage`, structured search errors via `flashErrorMessage`.
Reuse the appropriate existing helper rather than add another extractor.
Replacing `error.message || fallback` with `errorMessage` expands accepted
rejection shapes; replacing it with `serverMessage` also changes the fallback
for body-less HTTP failures. Treat those as intentional changes with focused
tests, not mechanically equivalent substitutions. Preserve fixed generic
messages and editor parse diagnostics.

### Turbo navigation

Use Turbo Drive by default on ordinary Rails management and admin pages.
`application.js` enables Drive; Rails owns navigation URLs and rendered
HTML, while Stimulus owns behavior and widget lifecycle. Do not add global form
helpers that opt every form out of Turbo.

Management form actions should use Rails path helpers so they inherit the page's
protocol. An HTTPS page cannot submit a Turbo fetch to HTTP; keep protocol-changing
case navigation as a full-page transition. Reverse proxies must forward
`X-Forwarded-Proto` correctly so Rails generates redirects with the external
protocol. Do not reintroduce a blanket form opt-out to compensate for an incorrect
action URL or proxy configuration.

- Successful state-changing HTML submissions redirect with `status: :see_other`
  (303); validation failures render with `status: :unprocessable_content` (422).
  `ApplicationResponder` supplies these defaults for `respond_with`.
- Put `data-turbo-confirm` on the **form** for a destructive submission. With
  `button_to`, use `form: { data: { turbo_confirm: "…" } }`. Forms that explicitly
  opt out of Turbo use the `form-confirm` Stimulus controller instead.
- When to ask for confirmation, and when a switch saves by itself, is in
  [Design, UI and UX guidelines](docs/ui_guidelines.md#4-saving-and-confirming).
- Shared confirmation dialogs place Confirm before Cancel. Modal dismiss buttons
  use `btn-outline-secondary`, with the same hover and focus treatment on core
  and management pages; keep action-specific labels and confirmation colors.
- Use `requestSubmit()` for automatic submissions so validation and Turbo receive
  the submit event. Initialize widgets in Stimulus `connect()` and release
  listeners, timers, and widgets in `disconnect()`.
- Prepare widgets before `turbo:before-cache`: CodeMirror synchronizes its textarea
  and removes its generated DOM; `page-cache` clears Bootstrap overlays and body
  scroll locks. Mark one-time flash/animation content `data-turbo-temporary`.
  Cached previews and history visits reconnect controllers, so initialization must
  tolerate both. Do not rely on `DOMContentLoaded` for per-page behavior.
- Hover prefetch is disabled on management/admin layouts because legacy GET routes
  retain intentional entry/session effects. Application and API controllers reject
  requests marked `X-Sec-Purpose`, `Sec-Purpose`, or `Purpose: prefetch` before
  their callbacks. Keep both guards until a separate prefetch decision; see the
  [GET side-effect audit](#get-side-effect-audit).
- Broadcast `replace`/`update`/`append` streams, not refreshes. The layout's
  `<base href>` (kept for relative URLs under `RAILS_RELATIVE_URL_ROOT`) makes
  Turbo's refresh action visit the app root instead of reloading the page, so
  `broadcast_refresh_to`, `broadcasts_refreshes` and `turbo_refreshes_with` do not
  work here. Partials broadcast from jobs render without a request: they cannot
  use `current_user` or the session, and their forms carry no authenticity token,
  so keep those forms Turbo submissions, which send the page's CSRF meta token.
- Keep explicit opt-outs for authentication/session changes, mounted engines, and
  the AI prompt tester's direct POST-rendered output. Downloads that are fetched
  by JavaScript continue to use the download helpers. Any new opt-out must have a
  concrete lifecycle or response reason.

### GET side-effect audit

Judge Later submits a separate POST form, and logout submits a DELETE form with
Drive disabled. Both return 303; GET/HEAD cannot invoke these actions. Neither
requires an extra confirmation: deferring a rating and ending a session retain
their existing one-click behavior. Search-endpoint clone GET only builds an
unsaved form; scorer cloning already uses POST.

The remaining destinations require deliberate navigation and remain protected
by the global prefetch guards:

| Destination | Intentional GET effect / boundary |
| --- | --- |
| Judging `new` / `judge`, including `skip_judging` redirects | Random pair selection and session counter; Judge and milestone-resume links explicitly opt out of prefetch. |
| Core case entry and `/cases/new` | Case creation, legacy URL-supplied case/search settings, protocol analytics; full-page workspace boundary. |
| Home | Marks the displayed announcement viewed. |
| Book HTML/API reads using `set_book` | Enqueues view tracking to maintain recent-book ordering. |
| Mapper wizard entry | Deletes prior persisted wizard state to start fresh. |
| Authentication callbacks | Session/user/token effects; retain authentication opt-outs. |
| Proxy and mounted engines | Remote/engine-owned behavior; engine links retain Drive opt-outs and their implementation needs separate review before prefetch enablement. |

Other first-party management/admin GET actions build unsaved forms or read/filter
records. Case/rating/information-need export GETs serialize data; book export GET
polls status, while update starts the job. Do not infer mutations from route
names. The retained entry effects mean ordinary GETs are not universally pure;
this audit does not authorize enabling prefetch. Regression tests live in
`test/controllers/get_mutations_test.rb`; actual browser coverage is recorded in
`docs/manual-testing/tracking.yml`.

### Turbo on the case page

The case branch of `app/views/layouts/application.html.erb` loads Turbo through
`core_stimulus.js` for **Frames and Streams**, with `Turbo.session.drive = false`.
The case workspace and standalone analytics layout also declare
`<meta name="turbo-visit-control" content="reload">`: visiting either from a
Drive-enabled page must create a fresh document. Disabling Drive only in the
incoming bundle does not establish that boundary, because the previous page's
JavaScript would already be retained.

Keep full-page navigation for the case workspace until its stores, asynchronous
searches, and bundle lifecycle support Drive visits. Preserve Solr JSONP's HTTP
and protocol-switch requirements. Analytics loads Stimulus for its chart and
clipboard controllers but not Turbo, so its full-page boundary remains.

Frames and Streams remain available on the case workspace. Turbo treats content
inside a `<turbo-frame>` as navigatable regardless of the Drive setting, unless
that content explicitly opts out.

Keep interactive regions out of Turbo Frames unless their lifecycle is explicitly supported. When
server-rendered markup and client-side behavior have to sit together, let the owning Stimulus
controller reconcile the two (see `case_toolbar_controller.js`).

**Which mechanism re-renders a region depends on who owns the state.** Server-owned state — the case
name, try, scorer name, badges — re-renders through a Turbo Frame, because Rails can render it. The
case workspace's scores and search results cannot: live search runs browser → customer engine and
scoring runs client-side, so the server never sees the documents and has nothing to render from.
Those re-render from a client-side store that Stimulus controllers subscribe to, writing the DOM
directly. Reach for a Turbo Stream only when Rails is the source of truth for what changed; on this
page that is the exception, not the default. A rating must update scores immediately: the `scoring`
store's `rating-changed` event triggers a client-side `scoreAll()` (`utils/live_query_events.js`),
not a server round trip.

### Stimulus conventions

- Use targets for elements inside a controller's scope and typed values for controller configuration. Keep per-row data on the row when it represents dynamic client-side data rather than controller configuration.
- Use `data-action` for interactions and document/window events when the receiving controller owns the markup. Stimulus manages listener cleanup. Keep direct listeners for Bootstrap popover/tooltip content relocated outside that scope, and keep store subscriptions paired in `connect()` / `disconnect()`.
- Use outlets when asking a known peer controller to perform an operation. Keep named events for facts broadcast to multiple consumers or emitted by runtime modules, and stores for shared mutable state.
- Render static structure in ERB and populate targets. Client-computed query rows, results and scores stay in JavaScript. Keep interactive regions out of Turbo Frames unless their lifecycle is supported.
- **Rows built in the browser** clone a `<template>` rendered by ERB (`core/_query_list_templates.html.erb`). Keep those partials free of ERB tags other than comments: the Vitest specs load them verbatim through `test/javascript/support/view_template.js`, and `core_controller_test.rb` checks they render. Mark every point the controller fills in with `data-slot="name"`, never a class, a Bootstrap attribute, or another controller's target.
- **Key rows by record id and reuse them.** A list re-render updates existing rows in place (`li[data-query-id]` in `queries_list_controller.js`) instead of replacing them, so nested controllers keep their state (an open notes form, a half-typed draft) and only see real value changes. Child controllers react through `*ValueChanged` callbacks.
- **Compare record ids with `isSameId`** from `utils/record_identity.js`, not `===` or `String(a) === String(b)`: ids arrive as numbers or strings, and a missing id never matches.
- **Per-row data lives on the row.** A modal opened from a row reads the record id with `trigger.closest("[data-query-id]")` and current data from the live store, not from values copied onto the button when the row rendered.
- Before converting Boolean dataset checks, verify absent and empty values: Stimulus treats an empty value attribute as true. Value callbacks also run during connection.

ESLint enforces a per-controller count ceiling for direct `document.addEventListener` calls and `innerHTML` assignments, recorded in `config/stimulus_conventions_baseline.json`. New controllers have zero allowance. The AST check includes literal computed properties and compound assignments, and ignores reads, comments and strings. It prevents count growth; it does not detect replacing an old use with a different use, aliases or dynamically computed property names. Reduce the baseline when removing existing uses; increases require a documented scope/lifecycle reason reviewed with the change. Run `yarn lint:js` through the established Docker workflow.

### Core event bus

The case page's controllers and module-owned runtime talk to each other with `CustomEvent`s. Most go on `document`; a few stay on a store or on a controller's own element. Every event is emitted by one owner; the rest are listeners. Names are free-form strings, so grep the name before renaming one.

**Lifecycle rules**

- A Stimulus controller that listens on `document`, a store, or `window` adds the listener in `connect()` and removes it in `disconnect()` with the same function reference (keep it on `this`, e.g. `this.onScorePersisted`). Listeners on `this.element` follow the same pattern, so they do not leak when Turbo or a re-render replaces the element.
- Runtime modules in `utils/` (not Stimulus controllers) add their listeners once when the case runtime is built and never remove them. They live as long as the page. Do not create these runtimes more than once per page load.
- Fire-and-forget events must not assume a listener exists. When a controller needs a known peer to do something and report back, use a Stimulus outlet that returns a promise instead of an event with a callback (see **Outlets** below).
- Put an event on `document` only when the emitter and listener are not in the same DOM subtree. Otherwise dispatch on the element with `bubbles: true` and listen on the ancestor.
- Stores (`stores/*.js`) are `EventTarget`s. Listen to them directly, not through `document`.

**Stores** (`quepid_store.js`; listeners use `getCoreStores()`)

| Store | Events | Main listeners |
| --- | --- | --- |
| `queries` | `change`, `reset`, `search-started`, `search-completed`, `search-failed`, `error`, `command` | `queries-list` (`change`, `reset`, `search-started`, `search-failed`), `query-command-bridge` (`command`) |
| `documents` | `change`, `reset`, `command` | `queries-list` (`change`, `reset`), `query-command-bridge` (`command`) |
| `scoring` | `rating-changed`, `change`, `scoring-complete` | `qscore-case` and `qgraph` (`scoring-complete`), `qscore-case` (`rating-changed`), `utils/live_query_events` (`rating-changed`) |
| `diff` | `change` | none today; `qscore-case` reads it on demand |

**`document` events**

`detail` is the payload contract. Ids are numbers unless noted; listeners compare them with `isSameId` (`utils/record_identity.js`).

| Event | `detail` | Emitter | Listeners |
| --- | --- | --- | --- |
| `core-bootstrap:failed` | `{ error }` | `core-bootstrap` | none in the app (Playwright and tests read it) |
| `quepid:case-selected` | `{ caseNo, caseName, bookId, bookName }` (book fields `null` when unset) | `utils/case_runtime` | none; `coreWorkspace.caseState` reads the selected record directly |
| `quepid:case-renamed` | `{ caseNo, caseName }` | `utils/case_runtime` | `case-toolbar` |
| `quepid:case-header-stale` | `{ caseNo, reason }` | `utils/case_runtime`, `case-embedder-core`, other surfaces that change header state (contract in `core/_case_header.html.erb`) | `case-toolbar` (refetches the header frame) |
| `quepid:case-team-changed` | `{ action, caseNo, team: { id, name } }` | `share-case-core` | none in the app (tested only) |
| `case-settings:updated` | `{ caseNo, lastTry }` | `utils/settings_runtime` | `tune-relevance` (`keepDrawerOpen`) |
| `pick-scorer:selected` | `{ caseId, scorer }` | `pick-scorer-core` | `case-toolbar`, `qscore-case`, `utils/live_query_events` |
| `query-options:saved` | `{ queryId, options }` (no `caseId`: listeners treat it as the current case) | `query-options-core` | `utils/live_query_events` |
| `judgements:queries-need-reload`, `imports:queries-need-reload` | `{ caseId }` | `judgements-core`, `import-ratings-core` | `utils/live_query_events` (reloads only for the current case) |
| `quepid:case-book-updated` | `{ caseId, bookId, bookName, autoPopulateBookPairs, autoPopulateCaseJudgements }` | `utils/case_runtime` (fresh read or successful settings save) | `utils/live_query_events` (reconfigures book sync) |
| `quepid:query-vectors-changed` | `{ caseId, queries }` (`queries` keyed by query id: `{ status, reason }`) | `case-embedder-core` (page load, save, re-vectorize, polls during a run) | `utils/live_query_events` (badges; reloads options and re-searches a query whose vector became current) |
| `queries-state:changed` | none | `utils/live_query_runtime_owner` | `queries-list`, `add-query` |
| `query-diffs:refreshed` | `{ success }` | `utils/live_query_runtime_owner` | `qscore-case` |
| `case-score:persisted` | `{ caseId }` | `qscore-case` | `qgraph` |
| `annotations:changed` | `{ caseId }` | `annotations` | `qgraph` |
| `query-delete:completed` (Stimulus `dispatch` with `target: document`; a re-render can detach the button mid-request) | `{ queryId }` | `query-delete` | `queries-list` |
| `move-query-core:completed` (Stimulus `dispatch`; the modal is outside the list) | `{ caseId, queryId, targetCaseId }` | `move-query-core` | `queries-list` |
| `flash:show`, `flash:hide` | `{ type, message, target, html }`, `{ target }` | `utils/flash.js` (`coreFlash`) | `flash` |

**Element-scoped events** (dispatched on a controller's element, handled by an ancestor or a named sibling)

| Event | Emitter | Listener |
| --- | --- | --- |
| `dynamic-modal:close` | `utils/dynamic_modal` (on the cloned wrapper) | `dynamic-modal` |
| `rating-popover:rate`, `rating-popover:reset` | `rating-popover` (bubbles) | `search-results`, `missing-documents` |
| `search-result:show-document`, `query-notes:close` | `search-result`, `query-notes` (bubbles) | `search-results` |
| `query-row:toggle` | `queries-list` (on the search-results element); `query-row` also fires a Stimulus `dispatch("toggle")` | `search-results`, `queries-list` |
| `query-notes:open` | `search-results` | `query-notes` |
| `add-query:submit` | `add-query` | `query-lifecycle` (ancestor) |
| `add-query:complete` | `query-lifecycle` | `add-query` |

**Outlets** (a controller calls a peer directly; selectors are document-wide, so a controller on `<body>` is reachable from any modal)

| Caller | Outlet (selector) | Methods |
| --- | --- | --- |
| `diff-core` | `snapshot-bridge` (`body`) | `currentSelections()`, `apply({ selections, snapshotsUrl })`, `clear()`, `delete({ snapshotId, snapshotsUrl })` |
| `take-snapshot-core` | `snapshot-bridge` (`body`) | `create({ caseId, name, recordDocumentFields })` |
| `wizard-launcher` | `wizard` (`#wizardModal`) | `open()` |
| `case-toolbar` | `pane` (`.pane_container`) | `toggle()` |
| `judgements-core` | `share-case-core` (`#shareCaseModal`) | `openFromExternal(caseNo)` |
| `query-explain` | `queries-list` (`#query-container`) | `explainData(queryId)`, `renderQueryTemplate(queryId)` |
| `query-delete`, `move-query-core` | `query-command-bridge` (`body`) | `queryRemoved({ caseId, queryId })` |
| `core-bootstrap` | `case-toolbar` (`#case-actions`) | `showActions()` |

Outlet methods that do work return a promise and reject on failure; the caller shows the error. A missing outlet throws when the caller touches it, so the failure is visible instead of a silent hang. `wizard-launcher` and `core-bootstrap` are the exceptions: they check `hasWizardOutlet` / `hasCaseToolbarOutlet`, because a page without the wizard modal has nothing to auto-open, and a toolbar that connects after bootstrap reads `window.quepidCoreBootstrap.ready` itself.

Stimulus `this.dispatch()` calls (`query-delete:completed`, `move-query-core:completed`, `queries-list:sort-state-changed`, `queries-list:drag-start`, `query-row:toggle` as above, `text-paste:paste`) are prefixed with the controller identifier and are consumed through `data-action` attributes in the views, not `addEventListener`.

**Selected case ownership**

`utils/case_runtime` owns the selected case record and book settings.
`coreWorkspace.caseState` reads that record directly. Judgements and
CSV exports use fresh reads through the owner with Rails-provided URLs; concurrent
reads of the same URL share only their in-flight request. Responses from a prior
selection or superseded request cannot update the current record. A successful
book-settings save invalidates older reads and publishes
`quepid:case-book-updated`; refreshing the selected record publishes the same
notification so book sync follows externally changed settings too. Navigation
and query collections retain ids for their own loading lifecycle. Snapshot
lists have a separate lifecycle.

Global JavaScript event names are exported as `CORE_EVENTS` from
`utils/core_events`. ERB `@document` actions retain their literal names and must
be coordinated with that module. Controller-owned notifications use
`this.dispatch()`; direct calls to a known peer use outlets.

**Adding or changing an event**

1. Pick an owner. Only that controller or module dispatches the event. A second emitter is a sign you want a store instead.
2. Follow the naming in the tables: `noun:past-tense-verb` (`thing:changed`, `thing:saved`). Use the `quepid:` prefix only for case-level facts the whole page shares.
3. Add the listener in `connect()` and remove it in `disconnect()`, and cover both with a Vitest spec. Some specs already assert the dispatch, e.g. `share_case_core_controller.test.js` and `case_runtime.test.js`.
4. Update the tables above.

The remaining globals are `window.Stimulus` (Playwright specs look up controllers through it), `window.bootstrap` (`bootstrap_globals.js`, for the data API), Vega's `vegaEmbed` (`vega_globals.js`). Check their consumers before changing them; Angular compatibility globals are no longer required. CodeMirror is not global: import `fromTextArea` from `modules/editor`.

## Fonts

The *Aller* font face is from FontSquirrel, and the .ttf is converted into .woff2 format.
Declare its regular, italic, bold and bold-italic faces under one family in `fonts.css`; use `Aller, sans-serif` with CSS weight/style at call sites.

## How to develop Jupyterlite

Run the `./bin/setup_jupyterlite` to update the archive file `./jupyterlite/notebooks.gz`. This
also sets up the static files in the `./public/notebooks` directory. However, so that we don't check in hundreds of files,
we ignore that directory from Github. At `asset:precompile` time we unpack the `./jupyterlite/notebooks.gz` file instead.
This works on Heroku and the production Docker image.

To update the Jupyterlite version, change the release URL in `Dockerfile.prod` or run `./bin/setup_jupyterlite` locally to pull a new release.

Yes, Jupyterlite works in localhost. After running `./bin/setup_jupyterlite`, you can access the notebooks by navigating to http://localhost:3000/notebooks/ when running your local development server. Jupyterlite runs entirely in the browser, so it works the same way in development as it does in production.

## How do Personal Access Tokens work?

See this great blog post: https://keygen.sh/blog/how-to-implement-api-key-authentication-in-rails-without-devise/.

# Troubleshooting

This section covers common issues you might encounter during development and how to resolve them.

## Docker Issues

### Docker Container Won't Start

**Symptom**: `bin/docker server` fails to start or containers exit immediately.

**Solutions**:
1. Check if ports are already in use:
   ```bash
   lsof -i :3000
   ```
   Kill any processes using the required ports.

2. Check Docker logs:
   ```bash
   docker compose logs app
   ```

3. Reset Docker environment:
   ```bash
   bin/docker destroy
   bin/setup_docker
   ```

### Slow Docker Performance

**Symptom**: Development in Docker is running very slowly.

**Solutions**:
1. Increase resources allocated to Docker in Docker Desktop preferences
2. Check for large log files that might be slowing down volume mounts
3. Prune unused Docker resources:
   ```bash
   docker system prune -a
   ```

## Database Issues

### Choosing a database adapter

Quepid supports **MySQL**, **PostgreSQL**, and **SQLite**. For development and test, set `DB_ADAPTER` in `.env` or your shell environment:

| Database | `DB_ADAPTER` | Local service |
| --- | --- | --- |
| MySQL (default) | `mysql2` | `mysql` container or a local MySQL server |
| PostgreSQL | `postgresql` | `postgres` container or a local PostgreSQL server |
| SQLite | `sqlite3` | No separate server; uses `storage/development.sqlite3` and `storage/test.sqlite3` |

In production, set `DATABASE_URL` to select MySQL, PostgreSQL, or SQLite. If it is unset, Quepid uses SQLite at `storage/production.sqlite3`.

Both Docker images install all three adapter gems during the image build. For a fresh development setup, run `bin/setup_docker`, then start the app with `bin/docker s`; no separate `bundle install` is needed. Switching adapters does not require rebuilding the image. If you change `Gemfile` or `Gemfile.lock`, rebuild it with `docker compose build app`.

#### PostgreSQL

`DB_ADAPTER=postgresql` selects PostgreSQL. The `postgres` container exposes port 35432 on the host; other containers connect to `postgres:5432`.

For a step-by-step runbook - setup, day-to-day commands, psql access, and troubleshooting - see [docs/running_with_postgresql.md](docs/running_with_postgresql.md).

Adapter-specific behavior:

- `config/initializers/postgresql_schema_compatibility.rb` makes `db/schema.rb`'s MySQL-only column options loadable: it allows `size:` (a MySQL text/blob width hint that means nothing to PostgreSQL) and maps MySQL collation names, `_bin` to `"C"` and dropping the case-insensitive ones. **Columns that are case-insensitive on MySQL are therefore case-sensitive on PostgreSQL.** Application code no longer depends on that - email lookups and searches fold case in SQL - but keep it in mind when adding queries. Making the columns themselves behave as they do on MySQL would need `citext` or a nondeterministic ICU collation, which is a schema decision rather than a compatibility shim.
- `SelectionStrategy`'s weighted sampling, and anything else needing `RANDOM()` or a natural log, goes through `AdapterFunctions` rather than branching inline. These functions are spelled differently per adapter and getting one wrong returns wrong numbers rather than raising, so add new ones there rather than at the call site.

#### SQLite

`DB_ADAPTER=sqlite3` selects SQLite. No separate database server is needed.

Adapter-specific behavior:

- SQLite's default text comparison is already case-sensitive, matching the case-sensitive collation MySQL uses for `query_text` columns - no configuration needed.
- SQLite runs in WAL mode by default (readers don't block writers), and `config/database.yml`'s `timeout:` gives a busy connection a retry window before failing - but SQLite still allows only one writer at a time. Solid Queue's Dispatcher, Scheduler, and Worker processes all register themselves in the queue tables within the same window at boot, so an occasional `SQLite3::BusyException` there is expected, not a bug. Solid Queue's supervisor detects and restarts a process that dies this way automatically, so it shows up as noisy startup logs, not a lasting failure. Don't raise `WEB_CONCURRENCY` or `JOB_CONCURRENCY` above their defaults (0 and 1) when running SQLite - each adds another process writing to the same single file, which only makes this worse.
- `docker-compose.yml`'s `app` service still declares `depends_on: mysql`, so the `mysql` container starts (and Docker waits for it to be healthy) even when `DB_ADAPTER` is set to `sqlite3`. It's unused in that case, just an idle extra container - not a functional problem, but not the "zero extra infrastructure" experience SQLite is meant to give either. Making that dependency conditional (e.g. via Compose profiles) is a reasonable follow-up if it becomes annoying.
- A handful of tests that depend on MySQL-only behavior (e.g. VARCHAR length enforcement, which SQLite doesn't have) are skipped when running against SQLite - see `AdapterFunctions.mysql?` usage in `test/`.
- `db/schema.rb` is authored from MySQL and carries MySQL-specific `charset:`/`collation:`/`size:` options; `config/initializers/sqlite3_schema_compatibility.rb` makes SQLite tolerant of loading it. **Don't run `db:migrate` (or anything that dumps schema) with a non-MySQL adapter** - Rails' `dump_schema_after_migration` (on by default outside production) would regenerate `db/schema.rb` from the SQLite connection instead, stripping those MySQL options for everyone. Author migrations and regenerate `db/schema.rb` against MySQL; use SQLite only for running the app/tests against an already-committed schema.

### Database Connection Errors

**Symptom**: Rails can't connect to the database.

**Solutions**:
1. With the default MySQL adapter, verify the container is running:
   ```bash
   docker compose ps mysql
   ```

2. Check database configuration:
   ```bash
   cat config/database.yml
   ```

3. Reset database:
   ```bash
   bin/docker r bin/rake db:drop db:create db:migrate db:seed
   ```

### Migration Errors

**Symptom**: Database migrations fail.

**Solutions**:
1. Check migration file for syntax errors
2. Try running migrations individually:
   ```bash
   bin/docker r bin/rake db:migrate:status
   bin/docker r bin/rake db:migrate:up VERSION=20230101000000
   ```

## Frontend Issues

### Asset Compilation Errors

**Symptom**: JavaScript or CSS assets fail to compile.

**Solutions**:
1. Check for JavaScript or CSS syntax errors:
   ```bash
   bin/docker r rails test:eslint
   bin/docker r rails test:stylelint
   ```

2. Clear asset cache:
   ```bash
   bin/docker r bin/rake assets:clobber
   bin/docker r bin/rake assets:precompile
   ```

3. Check Node.js and Yarn versions:
   ```bash
   bin/docker r node -v
   bin/docker r yarn -v
   ```

### Frontend assets not loading

**Symptom**: Quepid interface doesn't load properly.

**Solutions**:
1. Check browser console for errors
2. Clear browser cache and cookies
3. Verify that all JS dependencies are installed:
   ```bash
   bin/docker r yarn install
   ```

## Testing Issues

### Tests Failing Unexpectedly

**Symptom**: Tests that were previously passing are now failing.

**Solutions**:
1. Reset test database:
   ```bash
   bin/docker r bin/rake db:test:prepare
   ```

2. Check for changed fixtures or factory setups
3. Run tests with more verbosity:
   ```bash
   bin/docker r rails test -v
   ```

# QA

## Rails Pulse

Administrators can open **Admin > Rails Pulse** (`/admin/rails_pulse`) to inspect
requests, normalized SQL, background jobs and exceptions. Monitoring uses the
application database. Upstream defaults are retained, including disabled raw-SQL
and job-argument capture, hourly summaries and daily cleanup with 30-day retention
and per-table record caps. The route requires an administrator in every environment;
the engine also authorizes administrators outside development/test.

Deployments must run the regular Rails migrations before restarting web and worker
processes. A new installation shows a setup screen until requests and summaries
exist. For an immediate development summary, run
`rails runner 'RailsPulse::SummaryJob.perform_now(Time.current.beginning_of_hour)'`
in the existing server container.

## Staging deployment

There is a code deployment pipeline to the http://quepid-staging.herokuapp.com site that
is run on successful commits to `main`.

If you have pending migrations you will need to run them via:

```bash
heroku run bin/rake db:migrate -a quepid-staging
heroku restart -a quepid-staging
```

## Manual testing tracker

For comparison baselines and capture conventions, follow
[Screenshot capture and diffing](docs/screenshot_review.md#comparison-baselines).

During incremental development, use a representative sample of affected browser
flows per meaningful batch, including a success and an error path when relevant.
A full manual sweep is not required for every commit. Record the sampled coverage
and deferred flows in the task doc, and update only scenarios actually exercised.
Run the broader pass separately before declaring full manual coverage; expand the sample
when a failure or a higher-risk behavior change warrants it.

Run `ruby bin/manual_test_status --due-only` to find scenarios needing review.
Keep `last_run` as the actual test time. Uncommitted files are compared by edit
time; committed files are due only when both their edit and commit times are
newer than the test. Editing, testing, then committing the same files therefore
keeps the verification current. Never-run scenarios and the default 90-day
expiry still make a scenario due.

This is a timestamp heuristic. Fresh clones or rebases can still report due;
tools that preserve or backdate file timestamps can hide changes.

See [the manual testing guide](docs/manual-testing/README.md) for scenarios and
coverage recording.

## Requiring search endpoint proxying

`REQUIRE_PROXY_FOR_ALL_SEARCH_ENDPOINTS=true` requires proxying when endpoints
are created or edited. It defaults to false and is independent of desktop mode.
Endpoint forms hide the proxy switch and JSONP choice; the case wizard uses GET
for new Solr drafts because JSONP cannot be proxied. The wizard rejects incompatible
existing endpoints at selection, validation and Finish; edit them first or configure
a new endpoint. Startup warns about incompatible
existing endpoints without changing them. Review those endpoints explicitly;
this flag does not migrate their settings or prevent their existing direct searches.
The credential-only proxy setting remains independently configurable.

## Proxying to internal search engines

The proxy refuses targets that resolve to loopback, link-local or private
addresses (RFC1918, carrier-grade NAT, IPv6 unique-local) to prevent SSRF.
Anything not explicitly allowed stays blocked.

To proxy to an engine on an internal network, set
`PROXY_ALLOWLIST_ADMIN_MANAGED=true` and restart once. Quepid administrators
then get a Proxy Allowlist page in the admin area, where they can add, edit and
remove networks (CIDR ranges or single IPs) and hostnames, without a further
restart. A network entry matches on the resolved IP, and every address a
hostname resolves to must be allowed; a host entry may reach private addresses
for that name, but link-local addresses (including cloud metadata) stay
blocked either way. Entries have hard limits: they can never reach loopback
(including `0.0.0.0`) or link-local addresses, and networks broader than /16
(IPv4) or /48 (IPv6) are refused. Changes apply to the next proxied request.
Each entry records who added it and who last changed it, and every add, edit
and remove is written to the Rails log. Entries apply to every logged-in
user's proxy requests, and the first account to sign up becomes an
administrator, so only enable the flag once your administrator accounts
exist. Turning the flag off ignores stored entries without deleting them. The
development `docker-compose.yml` turns the flag on so the end-to-end tests
cover the page.

Code that contacts an address a user entered must check the allowlist itself; see
[Security rules for code](docs/security.md#1-check-the-address-before-you-contact-it).

## Seed Data

The following accounts are created through the `bin/setup_docker` process. They all follow the following format:

```text
email: quepid+[type]@o19s.com
password: password
```

where type is one of the following:

* `admin`: An admin account
* `realisticActivity`: A user with a various cases that demonstrate Quepid, including the Haystack Rating Party demo case and book and is a member of the 'OSC' team.
* `100sOfQueries`: A user with a Solr case that has 100s of queries (usually disabled)
* `1000sOfQueries`: A user with a Solr case that has 1000s of queries (usually disabled)
* `oscOwner`: A user who owns the team 'OSC'
* `oscMember`: A user who is a member of the team 'OSC'
