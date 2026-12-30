# Data Mapping

## Before you build: what Quepid already has

Look here before you plan a feature that needs one of these. The table lists only what is easy to
miss or risky to get wrong; it is not a list of every model. Screens have their own table, in the
[UI guidelines](./ui_guidelines.md#9-building-blocks). Rules with a "security" link are explained in
[Security rules for code](./security.md).

| You need to… | Use | Rule |
| --- | --- | --- |
| Call an LLM, embedding or search provider from the server | `Connection`, and `ConnectionProvider` for what each provider can do | Let the user choose a connection; don't ask for a URL or key again. See [ADR 0005](./adr/0005-connections-for-external-services.md) |
| Reach the search engine a case is tuned against | `SearchEndpoint`, through the case's `Try` | It is not a `Connection`: it also holds how to query the engine and read its results |
| Contact an address that a user entered | `ProxyAllowlist#allowed_addresses` | Check before the first request; the shared HTTP clients don't do it for you ([security](./security.md#1-check-the-address-before-you-contact-it)) |
| Store a password or key | `encrypts`, as in `Connection` and `SearchEndpoint` | Show it masked, and never put it in logs or error messages ([security](./security.md#2-keep-passwords-and-keys-secret)) |
| Find the records a user may see | `current_user.cases_involved_with` and the other `*_involved_with` methods; `AiJudge.for_user` for judges | Never look up an id from a request with a plain `find` ([security](./security.md#3-look-records-up-through-what-the-user-may-see)) |
| Share a record with teams | `TeamSharing` | It checks access and keeps teams the user can't see ([security](./security.md#4-share-through-teamsharing)) |
| Add many queries to a case, or order them | `Arrangement::List.normalize_in_order`, as `CaseImporter` does; `Query#insert_at` to place one, `#move_to` to move one | For many, set the order once at the end and then save; it only changes the records in memory |
| Run a case's queries in the background | `RunCaseEvaluationJob` | It saves a snapshot and a score, so don't write another search loop |
| Turn judgements into a case's ratings | `JudgementMerger`, through `RatingsManager` | Saving a judgement already starts the sync; wrap bulk changes in `JudgementSync.batch` |
| Write a CSV | `CsvExport` | It escapes values that a spreadsheet would run as formulas ([security](./security.md#5-export-csv-through-csvexport)) |
| Show progress of a background job | `ProgressBroadcaster` | It reaches only the owner and the record's teams |

When you add something that other features should reuse, or find one that is missing here, add a row
in the same pull request.

## Users/Teams

The `User` model is a typical model used for authenticating and authorizing a user in the app.

Everything starts with a user. The user owns entities they create, so if a user is removed all associated objects are removed as well.

In order to share stuff (eg. cases, scorers, etc) with other users, a user can create a `Team` and add any existing user to the team. Anything shared with a team is then shared with any members of the team.
The user that creates a `Team` is added as a member. Teams have no separate owner or member roles. A member is a `User` linked through `teams_members`; AI judges are also User records and use this relationship when shared with a team.

## Live interactions with Search Engine

Everything related with search starts with the `Case` model.
A case is an entity that encompasses everything that has to do with an experiment or a test or work to be done in relations to a search setup.

The `Case` itself is a connector of all of the different elements that go with it and serves as the central place to get to other entities. The main attribute of a case is its `name`.

A case has many queries. A `Query` is a representation of a search term and all of its relevant info.
A query starts with the `query_text`, but can also have `notes` or `options` associated with it. Queries can also be re-ordered within a case.
A query returns results from the search engine, but those results are not saved or modeled in Quepid, Quepid does not keep track of search results. However, each results can be assigned a `Rating`.

A rating is associated to the query using the `query_id` foreign key and to a search results through the `doc_id` attribute. The `doc_id` is the only thing Quepid saves related to search results.

Ratings for each result are summed up and turned into query score using a `Scorer`. Each query can either have a specific unit test style scorer, or use the case scorer. Scorers can be created by a user to be used on cases and shared with teams, or be created in an ad-hoc manner directly for a query as a unit test.  There is an argument for unit test style scorers should be their own model and not shared with case level scorers.

The score of each query is transformed into a percentile score for the case, and saved as a time series as the `Score` model. The user can also create an `Annotation` which would be associated to a score, in order to save notes throughout time to indicate what changes were made that resulted in a different case score.

Each case has its own settings, and those settings or configs are saved in the `Try` model. Each time the configs are changed, a new `Try` record is created in the db to keep a history of the changes throughout time. Tries represent tweaks where developers fiddle with the search engine configs and test the results. A history is kept in order to make it easy to go back to a point in time and start over.

A `Try` connects to the individual Search engine via a `SearchEndpoint`.   The `SearchEndpoint` has a variety of properties that configure access. We have some like Solr or OpenSearch.  However, the SearchAPI variation of a `SearchEndpoint` lets you provide some custom JavaScript to map from any search response format to the specific one that Quepid expects.

The last remaining piece of the puzzle is `Snapshot`/`SnapshotQuery`/`SnapshotDoc`. A snapshot represents a snapshot of a point in time in history of queries and search results. The `Snapshot` model itself has a `name`, a reference to the case, and a time stamp. `SnapshotQuery` is a join model between a `Query` and a `Snapshot`. And a `SnapshotDoc` represents the `doc_id` of the result as well as the position they appear at in the search results at the time the snapshot was taken.

## Collecting Feedback on Search Quality

To support collecting search feedback from multiple Users, we introduced a similar data structure to Cases/Queries/Ratings that starts with a `Book`.   A `Book` represents a set of queries and their results, modeled as `QueryDocPair`'s.   Each `QueryDocPair` can have multiple `Judgements`, each made by a unique `User`.   

Unlike a `Case` datamodel that is meant for live interaction with a SearchEndpoint, the Book is meant to support a offline interaction model for gathering Judgements.

The data modeled by a Book can be imported back into a Case.  We take the rateable Judgements for a QueryDocPair (skipping ones marked unrateable or judge-later), combine them into one value, and use that to populate the Rating for the corresponding Query in the Case. `RatingsManager#calculate_rating_from_judgements` combines them like this: one or two judgements are averaged; with three or more it takes the three highest, and uses their shared value if they agree or the lowest of the three if they do not (so 3, 3, 1, 0 gives 1, not 1.75). Books that do not support implicit judgements round the result to an integer.

## Embedders

An `Embedder` turns text into a vector embedding (OpenAI, Voyage AI, Ollama, or any OpenAI-compatible server). Like a `SearchEndpoint`, it has an owner and is shared with teams through the `teams_embedders` join table. Reaching the provider and authenticating to it is a `Connection`'s job, not the embedder's own: an `Embedder` holds `connection_id`, the `provider` key (kept in sync with the connection's `provider`), `model`, and how to size the vectors (`dimensions` with `truncation`: `none`, `native` to ask the provider, or `client` to cut and re-normalize). Models that take an `instruction` get their input built from `input_template`. What each provider supports lives in code (`EmbedderProvider`), not in the database. `Embedder#fingerprint` changes whenever a setting that affects the vectors changes (including the connection's URL or provider), so vectors produced earlier can be recognised as stale. See ADR 0005 for why the URL and key moved to `Connection`.

A `Connection` always retains a responsible user owner. Private connections can be selected only by that owner. An administrator can create an explicitly `instance_wide` connection that everyone can select and administrators manage; its creator remains the responsible owner. Connections are not shared with teams. Instead, an owner shares a configured embedder: teammates can use, test and edit that embedder with its existing connection without gaining permission to attach the private connection to another embedder. A clone needs a connection its new owner can select. Existing cases keep their assigned embedder when it is unshared. AI judges keep no credentials of their own either: each calls its provider through a connection, and the same ownership rules apply to choosing one.

A `Case` can point at one embedder through `embedder_id`, the same way it points at its `Scorer`. Books have no embedder.

Vectorising a case's queries stores, in each `Query`'s `options`, `query_vec` (the vector, readable by search templates as `#$qOption.query_vec##`) and `query_vec_meta` (which embedder, provider, model, size and settings fingerprint produced it, a digest of the exact text sent, and when), or `query_vec_error` after a failed attempt. `QueryVectorStatus` compares these with the case's embedder to say whether each query's vector is current, pending, stale or failed. These keys are not copied into a book's query/doc pairs.

## Other

Quepid provides scorers that are written by the OSC team for everyone to use, those `Scorer`'s are tagged with the `communal` flag as `true`, and the default scorers are created when seeding the db (using `bin/rake db:seed` or `bin/rake db:setup`).

## Entity Relationship Diagram

![Quepid data model](images/erd.png)

> Regenerate with `bin/docker r bundle exec rake erd:image`.
