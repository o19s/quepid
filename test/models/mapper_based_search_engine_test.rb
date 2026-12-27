# frozen_string_literal: true

require 'test_helper'

class MapperBasedSearchEngineTest < ActiveSupport::TestCase
  describe '.all' do
    it 'returns MapperBasedSearchEngine instances' do
      assert(MapperBasedSearchEngine.all.all?(MapperBasedSearchEngine))
    end

    it 'includes the Vespa definition with mapper code loaded from disk' do
      vespa = MapperBasedSearchEngine.all.find { |engine| 'vespa' == engine.id }

      assert vespa
      assert_equal 'Vespa', vespa.name
      assert_not vespa.supports_direct_document_lookup
      assert_equal 'searchapi', vespa.search_engine
      assert_equal File.read(Rails.root.join('db/mapper_based_search_engines/vespa.js')), vespa.mapper_code
    end

    it 'lets Vespa auto-switch between GET and POST, wrapping bare text under yql' do
      vespa = MapperBasedSearchEngine.find('vespa')

      assert_equal 'AUTO', vespa.api_method
      assert_equal 'yql', vespa.bare_query_param
    end

    it 'includes the Qdrant definition with mapper code loaded from disk' do
      qdrant = MapperBasedSearchEngine.all.find { |engine| 'qdrant' == engine.id }

      assert qdrant
      assert_equal 'Qdrant', qdrant.name
      assert_not qdrant.supports_direct_document_lookup
      assert_equal 'searchapi', qdrant.search_engine
      assert_equal File.read(Rails.root.join('db/mapper_based_search_engines/qdrant.js')), qdrant.mapper_code
    end

    it 'gives every definition a unique id and a mapper file that exists' do
      engines = MapperBasedSearchEngine.all

      assert_equal engines.map(&:id).uniq.size, engines.size

      engines.each do |engine|
        assert_path_exists Rails.root.join(engine.mapper_file), "#{engine.id} points at a missing mapper file"
      end
    end

    # The endpoint pages render image_tag("#{id}-icon.png"), which raises on a missing asset.
    it 'gives every definition an endpoint icon' do
      engines = MapperBasedSearchEngine.all

      engines.each do |engine|
        assert_path_exists Rails.root.join("app/assets/images/#{engine.id}-icon.png"), "#{engine.id} has no icon"
      end
    end
  end

  describe 'the Qdrant definition' do
    let(:qdrant) { MapperBasedSearchEngine.find('qdrant') }

    it 'is offered unless turned off, and stays findable for existing endpoints' do
      assert_predicate qdrant, :enabled?

      AppSetting.current.update!(qdrant_enabled: false)

      assert_not MapperBasedSearchEngine.find('qdrant').enabled?
      assert_predicate MapperBasedSearchEngine.find('vespa'), :enabled?
    end

    # Qdrant's /points/query response carries no total, so numberOfResultsMapper can only
    # report the docs already on screen and "Peek at the next page" can never light up.
    # Naming the pagination params would also make splainer-search inject them as strings,
    # which Qdrant's API rejects - see the comments on the definition.
    it 'does not claim pagination support or name pagination params' do
      assert_not qdrant.supports_pagination
      assert_nil qdrant.pagination_hits_param
      assert_nil qdrant.pagination_offset_param
    end

    it 'ships a live endpoint pointing at the quepid-tmdb cluster\'s tmdb collection' do
      assert_includes qdrant.search_url, '.cloud.qdrant.io/collections/tmdb/points/query'
      assert_includes qdrant.url_format, '/collections/'
      assert_includes qdrant.url_format, '/points/query'
    end

    # Qdrant authenticates with its own api-key header rather than HTTP Basic. The shipped
    # key must stay scoped to read-only access on the tmdb collection - if a future swap
    # widens that scope, this should fail loudly rather than silently ship a stronger
    # credential.
    it 'ships a real api-key header scoped to read-only access on the tmdb collection' do
      assert_not qdrant.supports_basic_auth
      assert_equal 'Custom', qdrant.header_type

      token   = JSON.parse(qdrant.custom_headers)['api-key']
      payload = token.split('.')[1]
      payload = JSON.parse(Base64.decode64(payload.tr('-_', '+/')))

      assert_equal [ { 'collection' => 'tmdb', 'access' => 'r' } ], payload['access']
    end

    it 'supports rated docs lookup, which its mapper implements' do
      assert qdrant.supports_rated_docs_lookup
      assert_includes qdrant.mapper_code, 'ratedDocsQueryParamsMapper'
    end
  end

  describe 'the PostgreSQL definition' do
    let(:postgresql) { MapperBasedSearchEngine.find('postgresql') }

    it 'is offered only when PostgreSQL search is on' do
      assert_predicate postgresql, :enabled?
      with_postgres_search_enabled(false) { assert_not postgresql.enabled? }
    end

    it 'always proxies, since only Quepid can open the database connection' do
      assert postgresql.proxy_requests
      assert postgresql.supports_basic_auth
      assert_includes postgresql.url_format, 'postgresql://'
    end

    it 'binds the query text as a parameter rather than splicing it into the SQL' do
      query_params = JSON.parse(postgresql.query_params)

      assert_includes query_params['sql'], '$1'
      assert_not_includes query_params['sql'], '#$query##'
      assert_equal [ '#$query##' ], query_params['params']
    end

    it 'injects limit through its mapper and claims no pagination or rated-docs lookup' do
      assert postgresql.supports_request_args_mapper
      assert_includes postgresql.mapper_code, 'requestArgsMapper'
      assert_not postgresql.supports_pagination
      assert_not postgresql.supports_rated_docs_lookup
    end
  end
end
