# frozen_string_literal: true

require 'test_helper'

# Drives the MCP endpoint (app/mcp/) as a Rack app, so it runs whether or not
# MCP_SERVER mounted it in config/routes.rb.
class McpServerTest < ActionDispatch::IntegrationTest
  let(:doug) { users(:doug) }
  let(:matt) { users(:matt) }
  let(:joey) { users(:joey) }

  def setup
    @enabled = Rails.application.config.x.mcp_server_enabled
    Rails.application.config.x.mcp_server_enabled = true
  end

  def teardown
    Rails.application.config.x.mcp_server_enabled = @enabled
  end

  def token_for user
    user.api_keys.create!(token: SecureRandom.hex).token_digest
  end

  def mcp method, params = {}, token: nil
    headers = {
      'CONTENT_TYPE'    => 'application/json',
      'HTTP_ACCEPT'     => 'application/json, text/event-stream',
      # What a real client sends; Ahoy's bot detection would drop its events.
      'HTTP_USER_AGENT' => 'node',
    }
    headers['HTTP_AUTHORIZATION'] = "Bearer #{token}" if token
    body = { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
    Rack::MockRequest.new(RorMcp.endpoint).post('/', headers.merge(input: body))
  end

  def call_tool name, arguments, token:
    response = mcp('tools/call', { name: name, arguments: arguments }, token: token)

    assert_equal 200, response.status
    JSON.parse(response.body)['result']
  end

  def query collection, pipeline, token:
    result = call_tool('query_data_collections', { collection: collection, search_pipeline: pipeline }, token: token)

    assert_not result['isError'], result.dig('content', 0, 'text')
    JSON.parse(result.dig('content', 0, 'text'))
  end

  describe 'authentication' do
    test 'rejects a request without a valid API key' do
      assert_equal 401, mcp('tools/list').status
      assert_equal 401, mcp('tools/list', token: 'not-a-key').status
    end

    test 'rejects everything while MCP_SERVER is off' do
      token = token_for(doug)
      Rails.application.config.x.mcp_server_enabled = false

      assert_equal 401, mcp('tools/list', token: token).status
    end

    test 'lists the collections and tools' do
      response = mcp('tools/list', token: token_for(doug))
      names = JSON.parse(response.body)['result']['tools'].pluck('name')

      assert_includes names, 'query_data_collections'
      assert_includes names, 'create_case'
      assert_includes names, 'create_book'
      assert_includes names, 'rate_document'
      assert_includes names, 'create_try'
      assert_includes names, 'run_case_evaluation'
      assert_includes names, 'create_search_endpoint'
    end
  end

  describe 'collections' do
    test 'cases are scoped to the token owner and their teams' do
      ids = query('case', [ { '$project' => { 'id' => 1 } }, { '$limit' => 1000 } ], token: token_for(doug)).pluck('id')

      assert_includes ids, cases(:one).id
      assert_includes ids, cases(:shared_through_owned_team).id
      assert_not_includes ids, cases(:matt_case).id

      assert_empty query('case', [ { '$match' => { 'id' => cases(:one).id } } ], token: token_for(matt))
    end

    test 'queries join to their case' do
      kase = cases(:one)
      kase.queries.create!(query_text: 'mcp join')
      rows = query('query', [
                     { '$lookup' => { 'from' => 'case', 'localField' => 'case', 'foreignField' => '_id', 'as' => 'c' } },
                     { '$match' => { 'c.id' => kase.id, 'query_text' => 'mcp join' } },
                     { '$project' => { 'query_text' => 1, 'case_name' => '$c.case_name' } }
                   ], token: token_for(doug))

      assert_equal [ { 'query_text' => 'mcp join', 'case_name' => kase.case_name } ], rows
    end

    test 'snapshot docs carry the current rating and follow case visibility' do
      owner = users(:random)
      rows = query('snapshot_doc', [
                     { '$lookup' => { 'from' => 'snapshot_query', 'localField' => 'snapshot_query',
                                      'foreignField' => '_id', 'as' => 'sq' } },
                     { '$match' => { 'sq.id' => snapshot_queries(:first_snapshot_query).id } },
                     { '$project' => { 'doc_id' => 1, 'rating' => 1 } }
                   ], token: token_for(owner)).index_by { |r| r['doc_id'] }

      assert_in_delta 1.0, rows['doc_a']['rating']
      assert_nil rows['doc_b']['rating']

      assert_empty query('snapshot_doc', [ { '$match' => { 'id' => snapshot_docs(:a_doc).id } } ],
                         token: token_for(matt))
    end

    test 'the coverage pipelines of the skills work' do
      owner = users(:random)
      snapshot = snapshots(:a_snapshot)
      lookup = { '$lookup' => { 'from' => 'snapshot_query', 'localField' => 'snapshot_query',
                                'foreignField' => '_id', 'as' => 'sq' } }
      top_k = { 'sq.snapshot' => snapshot.id, 'rated_only' => false, 'position' => { '$lte' => 10 } }
      count = { '$group' => { '_id' => '$sq.query', 'docs' => { '$count' => {} } } }

      totals = query('snapshot_doc', [ lookup, { '$match' => top_k }, count ], token: token_for(owner))
      unrated = query('snapshot_doc', [ lookup, { '$match' => top_k.merge('rating' => nil) }, count ],
                      token: token_for(owner))

      assert_equal 4, totals.pluck('docs').sum
      assert_equal 3, unrated.pluck('docs').sum
    end

    test 'search endpoint credentials are not queryable' do
      result = call_tool('query_data_collections',
                         { collection:      'search_endpoint',
                           search_pipeline: [ { '$project' => { 'basic_auth_credential' => 1 } } ] },
                         token: token_for(doug))

      assert result['isError']
    end
  end

  describe 'tools' do
    test 'create_case, create_query, rate_document and delete_query' do
      token = token_for(doug)
      kase = JSON.parse(call_tool('create_case', { case_name: 'From MCP' }, token: token).dig('content', 0, 'text'))

      assert_equal doug.id, kase['owner_id']
      assert_equal 1, Case.find(kase['id']).tries.count

      query = JSON.parse(call_tool('create_query', { case_id: kase['id'], query_text: ' boots ' },
                                   token: token).dig('content', 0, 'text'))

      assert_equal 'boots', query['query_text']

      call_tool('rate_document', { query_id: query['id'], doc_id: 'doc1', rating: 3 }, token: token)

      assert_in_delta 3.0, Query.find(query['id']).ratings.find_by(doc_id: 'doc1').rating

      call_tool('delete_query', { query_id: query['id'] }, token: token)

      assert_not Query.exists?(query['id'])
    end

    test 'records the same analytics events as the REST API' do
      token = token_for(doug)

      assert_difference -> { Ahoy::Event.where(user_id: doug.id, name: 'cases:created_a_case').count } do
        call_tool('create_case', { case_name: 'Tracked from MCP' }, token: token)
      end

      kase = doug.cases.find_by(case_name: 'Tracked from MCP')

      assert_difference -> { Ahoy::Event.where(user_id: doug.id).count } do
        call_tool('create_query', { case_id: kase.id, query_text: 'tracked' }, token: token)
      end
      assert_nil Ahoy.instance
    end

    test 'cannot change a case the user cannot see' do
      result = call_tool('update_case', { case_id: cases(:one).id, case_name: 'hijack' }, token: token_for(matt))

      assert result['isError']
      assert_not_equal 'hijack', cases(:one).reload.case_name
    end

    test 'create_try copies the parent try and changes only what is given' do
      kase = cases(:case_with_two_tries)
      parent = kase.tries.find_by(try_number: kase.last_try_number)
      parent.curator_variables.create!(name: 'boost', value: '2')
      parent.curator_variables.create!(name: 'mm', value: '1')
      result = JSON.parse(call_tool('create_try', { case_id: kase.id, query_params: 'q=#$query##&defType=edismax',
                                                    curator_vars: { mm: 3 } },
                                    token: token_for(joey)).dig('content', 0, 'text'))
      try = kase.tries.find_by(try_number: result['try_number'])

      assert_equal parent.try_number + 1, try.try_number
      assert_equal try.try_number, kase.reload.last_try_number
      assert_equal 'q=#$query##&defType=edismax', try.query_params
      assert_equal parent.search_endpoint_id, try.search_endpoint_id
      assert_equal parent, try.parent
      assert_equal parent.curator_vars_map[:boost], try.curator_vars_map[:boost]
      assert_in_delta 3.0, try.curator_vars_map[:mm].to_f
    end

    test 'create_try refuses a search endpoint the user cannot see' do
      kase = cases(:case_with_two_tries)
      hidden = SearchEndpoint.where.not(id: joey.search_endpoints_involved_with.select(:id)).first
      result = call_tool('create_try', { case_id: kase.id, search_endpoint_id: hidden.id }, token: token_for(joey))

      assert result['isError']
    end

    test 'run_case_evaluation queues the job for a visible case only' do
      kase = cases(:case_with_two_tries)

      assert_enqueued_with(job: RunCaseEvaluationJob) do
        result = call_tool('run_case_evaluation', { case_id: kase.id }, token: token_for(joey))

        assert_equal kase.last_try_number, JSON.parse(result.dig('content', 0, 'text'))['try_number']
      end

      assert_no_enqueued_jobs(only: RunCaseEvaluationJob) do
        assert call_tool('run_case_evaluation', { case_id: kase.id }, token: token_for(matt))['isError']
      end
    end

    test 'create_search_endpoint makes an endpoint create_try can use' do
      result = JSON.parse(call_tool('create_search_endpoint',
                                    { name: 'MCP ES', search_engine: 'es', api_method: 'POST',
                                      endpoint_url: 'http://es:9200/idx/_search' },
                                    token: token_for(joey)).dig('content', 0, 'text'))
      endpoint = SearchEndpoint.find(result['id'])

      assert_equal joey, endpoint.owner
      assert_includes joey.search_endpoints_involved_with, endpoint
      assert call_tool('create_search_endpoint', { name: 'x', search_engine: 'es', api_method: 'POST', endpoint_url: '' },
                       token: token_for(joey))['isError']
    end

    test 'create_book copies the scorer scale' do
      scorer = scorers(:communal_scorer)
      book = JSON.parse(call_tool('create_book', { name: 'MCP book', scorer_id: scorer.id },
                                  token: token_for(doug)).dig('content', 0, 'text'))

      assert_equal doug.id, book['owner_id']
      assert_equal scorer.scale, Book.find(book['id']).scale
    end
  end
end
