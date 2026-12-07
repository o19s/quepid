# frozen_string_literal: true

# A search engine the Create-a-Case wizard can offer as a tile beyond the built-in ones
# (Solr, Elasticsearch, OpenSearch, ...). Every instance drives the wizard's generic
# search_engine: 'searchapi' type, differentiated by mapper_code: JS functions
# (numberOfResultsMapper/docsMapper, and optionally ratedDocsQueryParamsMapper - see
# supports_rated_docs_lookup below) that translate the target API's response into
# Quepid's expected shape. A definition may point at a real, live demo endpoint with
# real credentials (as Vespa does below) so its tile works with zero setup; GET
# /api/mapper_based_search_engines serves every attribute here verbatim to any
# logged-in user, so only give a definition low-privilege, purpose-scoped credentials,
# never write/delete access.
class MapperBasedSearchEngine
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :id,                  :string
  attribute :name,                :string
  attribute :logo,                :string
  attribute :search_engine,       :string, default: 'searchapi'
  attribute :api_method,          :string
  attribute :proxy_requests,      :boolean, default: false
  attribute :supports_basic_auth, :boolean, default: true
  # Whether "Peek at the next page of results" can widen the request (e.g. Vespa's
  # hits/offset). Not every search API exposes an offset concept the wizard's generic
  # query_params template can drive, so this defaults to false rather than assuming it.
  attribute :supports_pagination, :boolean, default: false
  # The query_params key names for page size / offset (e.g. Vespa's 'hits'/'offset').
  # Deliberately no default: an engine claiming supports_pagination without naming both
  # of these is a config bug we want to surface (splainer-search's
  # searchApiSearcherPreprocessorSvc refuses to guess a key name), not silently fall back to
  # some other engine's convention.
  attribute :pagination_hits_param,   :string
  attribute :pagination_offset_param, :string
  # Whether "Already Rated Documents" (the Find-and-Rate-Missing-Documents modal) and
  # "Show only rated" (the queries list toggle) can look up a query's already-rated doc IDs
  # directly. Not every search API has a query syntax Quepid can use to build a "just these
  # IDs" filter generically (unlike Solr's {!terms f=id} or ES's terms query), so this
  # defaults to false rather than assume one - queries_list_controller.js disables "Show only
  # rated" and explains why when false. When true, mapper_file must define a
  # ratedDocsQueryParamsMapper(ratedIds, idField) function (query_service.js's
  # buildSearchApiRatedDocsQueryParams evaluates it, passing the case's own id field -
  # fieldSpec.id - as idField) - the actual ID-filter query syntax is the mapper's job, same
  # as numberOfResultsMapper/docsMapper above.
  attribute :supports_rated_docs_lookup, :boolean, default: false
  # Whether the mapper can provide a direct document URL for View Document.
  attribute :supports_direct_document_lookup, :boolean, default: false
  # Whether mapper_file defines requestArgsMapper(args, numberOfRows) to shape the outgoing
  # request itself (e.g. Qdrant's "limit", which can't be driven through
  # pagination_hits_param/pagination_offset_param - see the Qdrant definition's comment
  # below). Declaring this lets FetchService skip the V8 eval for presets that don't need it
  # (e.g. Vespa) without sniffing mapper_file's JS source for the function name.
  attribute :supports_request_args_mapper, :boolean, default: false
  attribute :search_url,          :string, default: ''
  attribute :url_format,          :string
  attribute :query_params,        :string
  # The query_params key to wrap bare (non-JSON) query text into when a user types plain
  # text directly into the Query Sandbox instead of JSON (e.g. Vespa's YQL: 'select * from
  # ...' rather than '{"yql": "select * from ..."}'). Nil means this engine only accepts
  # query_params as JSON - see Try#searchapi_args.
  attribute :bare_query_param,    :string
  attribute :custom_headers,      :string, default: ''
  attribute :header_type,         :string, default: 'None'
  attribute :field_spec,          :string
  attribute :id_field,            :string
  attribute :title_field,         :string
  attribute :test_query,          :string
  attribute :additional_fields,   default: -> { [] }
  attribute :mapper_file,         :string

  DEFINITIONS = [
    {
      id:                              'vespa',
      name:                            'Vespa',
      logo:                            'vespa',
      api_method:                      'AUTO',
      proxy_requests:                  true,
      supports_basic_auth:             false,
      # Vespa's query API takes hits/offset as plain top-level params alongside yql, so
      # the query runtime's paginate() can widen the request by bumping offset on each click.
      supports_pagination:             true,
      pagination_hits_param:           'hits',
      pagination_offset_param:         'offset',
      search_url:                      'https://a119b8dc.eb5f2dd2.z.vespa-app.cloud/search/',
      url_format:                      'https://<app>.<tenant>.z.vespa-app.cloud/search/',
      # hits/offset are deliberately not baked in here — they'd show up in the editable
      # Query Sandbox as if they were part of the query. query_service.js's
      # createSearcherFromSettings() passes pagination_hits_param/pagination_offset_param
      # (below) to splainer-search, which injects them at request-build time instead - the
      # same way query_service.js injects Solr's echoParams=all without persisting it into
      # query_params.
      #
      # api_method: 'AUTO' lets splainer-search pick GET or POST per request, based on the
      # hydrated query's length (searchApiSearcherPreprocessorSvc.js in splainer-search) -
      # a short query rides as a GET querystring (nicer to read/share), a long one (e.g.
      # ratedDocsQueryParamsMapper's "movie_id in (...)" list with many ratings) falls back
      # to POST so it isn't truncated by URL-length limits. Try#searchapi_args only picks
      # JsonArgParser (plain scalar values) over SolrArgParser (array-per-key values) when
      # query_params starts with '{', so this has to be real JSON for that path - or, since
      # bare_query_param above is set, plain YQL text typed directly into the Query Sandbox
      # works too.
      query_params:                    '{"yql": "select * from movies where title contains \"#$query##\" or overview contains \"#$query##\"", "ranking.profile": "bm25"}',
      bare_query_param:                'yql',
      # Vespa's own document id (e.g. "id:movies:movies::603") isn't a queryable field in
      # this schema ("where id = ..." 400s with "Field 'id' does not exist" - confirmed
      # against the live endpoint), so id_field points at movie_id instead: the schema's own
      # attribute field, which IS filterable and happens to hold the same value as the local
      # part of that envelope id. wizard_contracts.js's buildFieldSpec() builds field_spec as
      # "id:#{id_field}, ..." from this, so every new Vespa case picks up movie_id as its doc
      # id automatically - query_service.js passes that same id_field (as fieldSpec.id) into
      # ratedDocsQueryParamsMapper (mapper_file below), so it filters on whatever field a
      # given case's field_spec actually names, not a value hardcoded in the mapper.
      supports_rated_docs_lookup:      true,
      supports_direct_document_lookup: false,
      # Read-only Vespa Cloud data-plane token for the o19s demo tenant; scoped to query
      # access only, so exposure is bounded to someone running extra queries against the
      # demo index, not writing/deleting data.
      custom_headers:                  { Authorization: 'Bearer vespa_cloud_TR8wpJb6M2x0TltmxqTdupqA20rcAI5tAEfqHWbvsx5' }.to_json,
      header_type:                     'Custom',
      id_field:                        'movie_id',
      title_field:                     'title',
      test_query:                      '{"yql": "select * from sources * where true"}',
      additional_fields:               [ 'overview', 'cast', 'thumb:poster_path' ],
      mapper_file:                     'db/mapper_based_search_engines/vespa.js',
    },
    {
      id:                           'qdrant',
      name:                         'Qdrant',
      logo:                         'qdrant',
      api_method:                   'POST',
      # Qdrant enables CORS by default, but a self-hosted cluster is routinely on plain
      # http://host:6333 while Quepid is on https (mixed content), and the api-key header
      # below is forwarded through Quepid, same as Vespa. Custom headers remain
      # browser-visible; the demo key is deliberately scoped to read-only access.
      proxy_requests:               true,
      # Qdrant authenticates with its own 'api-key' header, not HTTP Basic.
      supports_basic_auth:          false,
      # Deliberately left at the false default even though /points/query does take
      # limit/offset: the response envelope ({ status, time, result: { points: [...] } })
      # carries no total, so numberOfResultsMapper can only ever report the number of docs
      # already on screen - and both "Peek at the next page of results" call sites gate on
      # numFound > docs.length, which that can never satisfy. Naming
      # pagination_hits_param/pagination_offset_param would not change that and would
      # actively break search: splainer-search's searchApiSearcherPreprocessorSvc defaults
      # those params as STRINGS ('10'/'0'), and Qdrant's Rust API rejects "limit": "10" with
      # a deserialization error. "limit" is instead injected as a real integer from
      # Try#number_of_rows when the query has no explicit limit, by requestArgsMapper (see mapper_file below),
      # called at request-build time both client-side (query_service.js) and server-side
      # (FetchService, via V8MapperExecutor#apply_request_args_mapper). The Query Sandbox
      # keeps an explicit limit and synchronizes it with Number of Results to Show in both
      # directions through the mapper's queryParamsSettingsMapper.
      supports_pagination:          false,
      supports_request_args_mapper: true,
      # A live demo tile, same idea as Vespa's: search_url points at the quepid-tmdb Qdrant
      # Cloud cluster's tmdb collection (restored per docs/endpoints_qdrant.md), so the tile
      # works with zero setup. url_format still shows self-hosted/other-cluster users the
      # general shape to paste their own collection into.
      search_url:                   'https://e23a5023-4f5c-492e-baa4-5b8dccf08dca.europe-west6-0.gcp.cloud.qdrant.io/collections/tmdb/points/query',
      url_format:                   'https://<cluster-id>.<region>.cloud.qdrant.io:6333/collections/<collection>/points/query',
      # BM25 rather than a dense embedding model: qdrant/bm25 is the one model Qdrant runs
      # locally inside the cluster, so this default works on self-hosted Qdrant as well as
      # Qdrant Cloud, where every other model requires Cloud Inference. It needs the
      # collection to carry a sparse vector (named 'bm25' here, hence "using"); swapping in
      # a dense Cloud model is a one-line edit in the Query Sandbox - replace the model with
      # e.g. sentence-transformers/all-minilm-l6-v2 and drop "using".
      #
      # JSON, not a query string: POST avoids the URL-length limits a GET request risks once
      # the query grows (e.g. ratedDocsQueryParamsMapper's has_id list gets long with many
      # ratings). Try#searchapi_args only picks JsonArgParser (nested JSON values) over
      # SolrArgParser (array-per-key values) when query_params starts with '{', so this has
      # to be real JSON for api_method: 'POST' to send a body Qdrant accepts.
      query_params:                 '{"query": {"nearest": {"text": "#$query##", "model": "qdrant/bm25"}}, "using": "bm25", "with_payload": true, "limit": 10}',
      # Qdrant can filter by point id (has_id) or by a payload key (match/any), so an
      # already-rated-docs lookup is expressible - see ratedDocsQueryParamsMapper.
      supports_rated_docs_lookup:   true,
      # Read-only Qdrant Cloud data-plane key for the quepid-tmdb cluster, scoped to query
      # access on the tmdb collection only ({"collection":"tmdb","access":"r"}), so exposure
      # is bounded to extra queries against the demo index, not writing/deleting data. A
      # self-hosted cluster with auth disabled ignores this header entirely.
      custom_headers:               { 'api-key': 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJhY2Nlc3MiOlt7ImNvbGxlY3Rpb24iOiJ0bWRiIiwiYWNjZXNzIjoiciJ9XSwic3ViamVjdCI6ImFwaS1rZXk6MTE0MjFhOTgtMGYzZi00YWFhLWI0MzYtMDg1YWJlODhhYmY3In0.sHTEd9DDdXirQ2MiY-OMAm5y5-bW5LJAtNFWezqUbfI' }.to_json,
      header_type:                  'Custom',
      # Qdrant's own point id, which is what a has_id filter matches on. A collection that
      # would rather key on a payload field can repoint this at that field by name; both
      # cases are handled by ratedDocsQueryParamsMapper.
      id_field:                     'id',
      title_field:                  'title',
      # No "query" and no prefetch makes /points/query degrade to returning points ordered
      # by id, so this works as a match-all smoke test against any collection, whether or
      # not it has the sparse bm25 vector the default query_params above needs.
      test_query:                   '{"with_payload": true, "limit": 1}',
      additional_fields:            [ 'overview', 'cast', 'thumb:poster_path' ],
      mapper_file:                  'db/mapper_based_search_engines/qdrant.js',
    },
    {
      id:                           'postgresql',
      name:                         'PostgreSQL',
      logo:                         'postgresql',
      api_method:                   'POST',
      # A browser cannot open a database connection: requests always go through Quepid,
      # where HttpClientService hands a postgresql:// URL to PostgresSearchService.
      proxy_requests:               true,
      # The database user and password, sent as the endpoint's Basic Auth credential
      # ("user:password"), which Quepid stores encrypted.
      supports_basic_auth:          true,
      # Results carry no total (see the mapper's numberOfResultsMapper).
      supports_pagination:          false,
      # "limit" is injected as a number from Try#number_of_rows, the same way as Qdrant's.
      supports_request_args_mapper: true,
      # No demo database ships with Quepid, so the URL starts empty.
      search_url:                   '',
      url_format:                   'postgresql://<host>:5432/<database>?sslmode=require',
      # Native full-text search over a tmdb-style "movies" table with a tsvector column;
      # docs/endpoints_postgresql.md has the table and variants (pg_trgm, pgvector, hybrid).
      # The query text is bound as $1, never spliced into the SQL.
      query_params:                 {
        sql:    "SELECT id, title, overview, ts_rank(search_vector, websearch_to_tsquery('english', $1)) AS score " \
                "FROM movies WHERE search_vector @@ websearch_to_tsquery('english', $1) ORDER BY score DESC",
        params: [ '#$query##' ],
      }.to_json,
      # An already-rated-docs lookup needs the table name, which only the case's SQL knows.
      supports_rated_docs_lookup:   false,
      id_field:                     'id',
      title_field:                  'title',
      test_query:                   { sql: 'SELECT 1 AS id, current_database() AS title' }.to_json,
      additional_fields:            [ 'overview' ],
      mapper_file:                  'db/mapper_based_search_engines/postgresql.js',
    }
  ].freeze

  # Quepid's own presets, then those of enabled plugins (Quepid::Plugins, docs/plugins.md).
  def self.all
    (DEFINITIONS + Quepid::Plugins.search_engines)
      .reject { |definition| 'postgresql' == definition[:id] && !PostgresSearchService.enabled? }
      .map { |definition| new(definition) }
  end

  def self.find id
    all.find { |engine| engine.id == id }
  end

  def mapper_code
    self.class.mapper_code_cache[mapper_file] ||= File.read(Rails.root.join(mapper_file))
  end

  # DEFINITIONS is a fixed, code-defined constant, so the mapper files it points at
  # never change at runtime; cache their contents instead of hitting disk on every
  # GET /api/mapper_based_search_engines request.
  def self.mapper_code_cache
    @mapper_code_cache ||= {}
  end
end
