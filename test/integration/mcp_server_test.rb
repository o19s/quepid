# frozen_string_literal: true

require 'test_helper'

# Drives the MCP endpoint (ActionMCP::Engine, tools in app/mcp/) as a Rack app.
class McpServerTest < ActionDispatch::IntegrationTest
  PROTOCOL = '2025-11-25'

  let(:doug) { users(:doug) }
  let(:matt) { users(:matt) }
  let(:joey) { users(:joey) }

  def token_for user
    user.api_keys.create!(token: SecureRandom.hex).token_digest
  end

  def post_mcp body, token: nil, session: nil, headers: {}
    env = {
      'CONTENT_TYPE'    => 'application/json',
      'HTTP_ACCEPT'     => 'application/json, text/event-stream',
      # What a real client sends; Ahoy's bot detection would drop its events.
      'HTTP_USER_AGENT' => 'node',
    }.merge(headers)
    env['HTTP_AUTHORIZATION'] = "Bearer #{token}" if token
    env.merge!('HTTP_MCP_SESSION_ID' => session, 'HTTP_MCP_PROTOCOL_VERSION' => PROTOCOL) if session
    Rack::MockRequest.new(ActionMCP::Engine).post('/', env.merge(input: body.to_json))
  end

  # initialize + notifications/initialized; returns the session id.
  def open_session token
    response = post_mcp({ jsonrpc: '2.0', id: 0, method: 'initialize',
                          params: { protocolVersion: PROTOCOL, capabilities: {},
                                    clientInfo: { name: 'test', version: '1' } } }, token: token)

    assert_equal 200, response.status, response.body
    session = response.headers['Mcp-Session-Id']
    post_mcp({ jsonrpc: '2.0', method: 'notifications/initialized' }, token: token, session: session)
    session
  end

  def mcp method, params = {}, token: nil
    session = token && open_session(token)
    post_mcp({ jsonrpc: '2.0', id: 1, method: method, params: params }, token: token, session: session)
  end

  def call_tool name, arguments, token:
    response = mcp('tools/call', { name: name, arguments: arguments }, token: token)

    assert_equal 200, response.status, response.body
    JSON.parse(response.body)['result']
  end

  # The parsed JSON of a tool that succeeded.
  def tool name, arguments, token:
    result = call_tool(name, arguments, token: token)

    assert_not result['isError'], result.dig('content', 0, 'text')
    JSON.parse(result.dig('content', 0, 'text'))
  end

  describe 'authentication' do
    test 'rejects a request without a valid API key' do
      assert_equal 401, mcp('tools/list').status
      assert_equal 401, post_mcp({ jsonrpc: '2.0', id: 0, method: 'initialize', params: {} }, token: 'not-a-key').status
    end

    test 'rejects a locked user' do
      token = token_for(doug)
      doug.update!(locked: true)

      assert_equal 401, post_mcp({ jsonrpc: '2.0', id: 0, method: 'initialize', params: {} }, token: token).status
    end

    test 'rejects a cross-origin browser request' do
      response = post_mcp({ jsonrpc: '2.0', id: 0, method: 'initialize', params: {} },
                          token: token_for(doug), headers: { 'HTTP_ORIGIN' => 'https://evil.example' })

      assert_equal 403, response.status
    end

    test 'lists the tools and the skill prompts' do
      token = token_for(doug)
      names = JSON.parse(mcp('tools/list', token: token).body)['result']['tools'].pluck('name')

      assert_includes names, 'list_cases'
      assert_includes names, 'get_snapshot_docs'
      assert_includes names, 'create_case'
      assert_includes names, 'rate_document'
      assert_includes names, 'create_try'
      assert_includes names, 'run_case_evaluation'
      assert_includes names, 'create_search_endpoint'
      assert_includes names, 'populate_book'
      assert_includes names, 'run_book_judges'
      assert_includes names, 'book_judging_status'
      assert_includes names, 'get_scorer'
      assert_includes names, 'update_scorer'
      assert_includes names, 'copy_case_ratings_to_book'

      prompts = JSON.parse(mcp('prompts/list', token: token).body)['result']['prompts'].pluck('name')

      assert_equal %w[diagnose-case run-experiment], prompts.sort
    end

    test 'serves a skill as a prompt' do
      response = mcp('prompts/get', { name: 'diagnose-case' }, token: token_for(doug))
      text = JSON.parse(response.body).dig('result', 'messages', 0, 'content', 'text')

      assert_match(/\A# Diagnose a case/, text)
    end
  end

  describe 'read tools' do
    test 'cases are scoped to the token owner and their teams' do
      ids = tool('list_cases', { limit: 1000 }, token: token_for(doug)).pluck('id')

      assert_includes ids, cases(:one).id
      assert_includes ids, cases(:shared_through_owned_team).id
      assert_not_includes ids, cases(:matt_case).id

      assert call_tool('list_queries', { case_id: cases(:one).id }, token: token_for(matt))['isError']
    end

    test 'get_scorer returns the code of a scorer the user can see' do
      scorer = tool('get_scorer', { scorer_id: scorers(:owned_scorer).id }, token: token_for(doug))

      assert_equal 'pass();', scorer['code']
      assert call_tool('get_scorer', { scorer_id: scorers(:owned_scorer).id }, token: token_for(matt))['isError']
    end

    test 'list_cases caps the limit' do
      assert_equal 1, tool('list_cases', { limit: 1 }, token: token_for(doug)).size
    end

    test 'snapshot docs carry the current rating and follow case visibility' do
      owner = users(:random)
      snapshot_query = snapshot_queries(:first_snapshot_query)
      rows = tool('get_snapshot_docs', { snapshot_id: snapshot_query.snapshot_id, query_ids: [ snapshot_query.query_id ] },
                  token: token_for(owner)).index_by { |r| r['doc_id'] }

      assert_in_delta 1.0, rows['doc_a']['rating']
      assert_nil rows['doc_b']['rating']

      assert call_tool('get_snapshot_docs', { snapshot_id: snapshot_query.snapshot_id }, token: token_for(matt))['isError']
    end

    test 'the coverage counts of the skills work' do
      owner = users(:random)
      snapshot = snapshots(:a_snapshot)
      totals = tool('get_snapshot_docs', { snapshot_id: snapshot.id, k: 10 }, token: token_for(owner))
      unrated = tool('get_snapshot_docs', { snapshot_id: snapshot.id, k: 10, unrated_only: true }, token: token_for(owner))

      assert_equal 4, totals.size
      assert_equal 3, unrated.size
    end

    test 'snapshot scores name their queries' do
      owner = users(:random)
      snapshot = snapshots(:a_snapshot)
      rows = tool('get_snapshot_scores', { snapshot_id: snapshot.id }, token: token_for(owner))

      assert_equal snapshot.snapshot_queries.count, rows.size
      assert(rows.all? { |row| row.key?('query_text') && row.key?('score') })
    end

    test 'book pairs and judgements page by id and follow book visibility' do
      judgement = Judgement.joins(:query_doc_pair).first
      book = judgement.query_doc_pair.book
      owner = User.all.find { |u| u.books_involved_with.exists?(book.id) }
      pairs = tool('list_query_doc_pairs', { book_id: book.id, limit: 1 }, token: token_for(owner))

      assert_equal [ book.query_doc_pairs.minimum(:id) ], pairs.pluck('id')
      assert_not pairs.first.key?('document_fields')
      assert_equal book.query_doc_pairs.where('id > ?', pairs.first['id']).order(:id).first&.id,
                   tool('list_query_doc_pairs', { book_id: book.id, after_id: pairs.first['id'], limit: 1 },
                        token: token_for(owner)).first&.fetch('id')

      rows = tool('list_judgements', { book_id: book.id, query_doc_pair_id: judgement.query_doc_pair_id },
                  token: token_for(owner))

      assert_includes rows.pluck('id'), judgement.id

      stranger = User.all.find { |u| !u.books_involved_with.exists?(book.id) }

      assert call_tool('list_judgements', { book_id: book.id }, token: token_for(stranger))['isError']
    end

    test 'search endpoints never show credentials' do
      rows = tool('list_search_endpoints', {}, token: token_for(doug))

      assert_not_empty rows
      assert(rows.none? { |row| row.key?('basic_auth_credential') || row.key?('custom_headers') })
    end
  end

  describe 'write tools' do
    test 'create_case, create_query, rate_document and delete_query' do
      token = token_for(doug)
      kase = tool('create_case', { case_name: 'From MCP' }, token: token)

      assert_equal doug.id, kase['owner_id']
      assert_equal 1, Case.find(kase['id']).tries.count

      query = tool('create_query', { case_id: kase['id'], query_text: ' boots ' }, token: token)

      assert_equal 'boots', query['query_text']

      tool('rate_document', { query_id: query['id'], doc_id: 'doc1', rating: 3 }, token: token)

      assert_in_delta 3.0, Query.find(query['id']).ratings.find_by(doc_id: 'doc1').rating
      assert_equal [ 'doc1' ], tool('list_ratings', { query_id: query['id'] }, token: token).pluck('doc_id')

      tool('delete_query', { query_id: query['id'] }, token: token)

      assert_not Query.exists?(query['id'])
    end

    test 'records the same analytics events as the REST API' do
      token = token_for(doug)

      assert_difference -> { Ahoy::Event.where(user_id: doug.id, name: 'cases:created_a_case').count } do
        tool('create_case', { case_name: 'Tracked from MCP' }, token: token)
      end

      kase = doug.cases.find_by(case_name: 'Tracked from MCP')

      assert_difference -> { Ahoy::Event.where(user_id: doug.id).count } do
        tool('create_query', { case_id: kase.id, query_text: 'tracked' }, token: token)
      end
      assert_nil Ahoy.instance
    end

    test 'cannot change a case the user cannot see' do
      result = call_tool('update_case', { case_id: cases(:one).id, case_name: 'hijack' }, token: token_for(matt))

      assert result['isError']
      assert_equal "Case #{cases(:one).id} not found", result.dig('content', 0, 'text')
      assert_not_equal 'hijack', cases(:one).reload.case_name
    end

    test "populate_book sends a snapshot's top k with the try's displayed fields to the case's book" do
      kase = cases(:james_bond_case)
      book = kase.book
      try = kase.tries.create!(try_number: 1, field_spec: 'id:_id, title:name, thumb:img, brand')
      query = kase.queries.create!(query_text: 'goldfinger')
      snapshot = kase.snapshots.create!(name: 'run', try: try)
      snapshot_query = snapshot.snapshot_queries.create!(query: query)
      snapshot_query.snapshot_docs.create!(doc_id: 'gf1', position: 1, fields: { name: 'Goldfinger', img: 'gf.jpg', brand: 'EON', plot: 'x' }.to_json)
      snapshot_query.snapshot_docs.create!(doc_id: 'gf2', position: 2, fields: { name: 'Thunderball' }.to_json)

      perform_enqueued_jobs only: PopulateBookJob do
        result = tool('populate_book', { case_id: kase.id, k: 1 }, token: token_for(doug))

        assert_equal [ book.id, snapshot.id, 1 ], result.values_at('book_id', 'snapshot_id', 'pairs')
      end

      pair = book.query_doc_pairs.find_by(query_text: 'goldfinger', doc_id: 'gf1')

      assert_equal({ 'title' => 'Goldfinger', 'thumb' => 'gf.jpg', 'brand' => 'EON' }, pair.document_fields)
      assert_not book.query_doc_pairs.exists?(doc_id: 'gf2')
    end

    test "run_book_judges starts the book's AI judges and reports them in book_judging_status" do
      book = books(:james_bond_movies)
      token = token_for(doug)

      assert_enqueued_with(job: RunJudgeJudyJob, args: [ book, users(:judge_judy), nil ]) do
        result = tool('run_book_judges', { book_id: book.id }, token: token)

        assert_equal [ users(:judge_judy).id ], result['started'].pluck('ai_judge_id')
      end

      status = tool('book_judging_status', { book_id: book.id }, token: token)

      assert_equal [ users(:judge_judy).id ], status['ai_judges'].pluck('ai_judge_id')
      assert call_tool('run_book_judges', { book_id: book.id }, token: token_for(matt))['isError']
    end

    test "copy_case_ratings_to_book stores a case's ratings as the user's judgements, skipping rewritten ones" do
      kase = cases(:james_bond_case)
      query = kase.queries.create!(query_text: 'moonraker')
      imported = query.ratings.create!(doc_id: 'mr1', rating: 1, updated_at: 2.days.ago)
      query.ratings.create!(doc_id: 'mr2', rating: 0)
      token = token_for(doug)
      args = { case_id: kase.id, unchanged_since: 1.day.ago.iso8601 }

      assert_no_enqueued_jobs only: JudgementFromRatingJob do
        assert_equal 1, tool('copy_case_ratings_to_book', args.merge(dry_run: true), token: token)['copying']
      end

      perform_enqueued_jobs only: JudgementFromRatingJob do
        tool('copy_case_ratings_to_book', args, token: token)
      end

      pair = kase.book.query_doc_pairs.find_by(query_text: 'moonraker', doc_id: imported.doc_id)

      assert_in_delta 1.0, pair.judgements.find_by(user: doug).rating
      assert_not kase.book.query_doc_pairs.exists?(query_text: 'moonraker', doc_id: 'mr2')
    end

    test 'update_book sets judgement merging and leaves omitted tiers alone' do
      book = books(:james_bond_movies)
      token = token_for(doug)
      tool('update_book', { book_id: book.id, judgement_merge_rule: 'first', judgement_merge_tiers: 'human,ai' }, token: token)

      assert_equal [ 'first', %w[human ai] ], book.reload.values_at(:judgement_merge_rule, :judgement_merge_tiers)

      tool('update_book', { book_id: book.id, name: 'Renamed', rank_depth: 100 }, token: token)

      assert_equal 100, book.reload.rank_depth

      assert_equal %w[human ai], book.reload.judgement_merge_tiers
      assert call_tool('update_book', { book_id: book.id, judgement_merge_tiers: 'robots' }, token: token)['isError']
    end

    test 'update_scorer changes only a scorer the user owns' do
      scorer = scorers(:owned_scorer)
      tool('update_scorer', { scorer_id: scorer.id, code: 'setScore(1);' }, token: token_for(doug))

      assert_equal 'setScore(1);', scorer.reload.code
      assert_equal 'Owned Scorer', scorer.name

      result = call_tool('update_scorer', { scorer_id: scorers(:communal_scorer).id, code: 'x' }, token: token_for(joey))

      assert result['isError']
      assert_equal 'Cannot edit a scorer you do not own', result.dig('content', 0, 'text')
    end

    test 'create_try says a name is too long' do
      kase = cases(:case_with_two_tries)
      result = call_tool('create_try', { case_id: kase.id, name: 'x' * 51 }, token: token_for(joey))

      assert result['isError']
      assert_includes result['content'].first['text'], 'Name is too long'
      assert_no_difference -> { kase.tries.count } do
        call_tool('create_try', { case_id: kase.id, name: 'x' * 51 }, token: token_for(joey))
      end
    end

    test 'create_try copies the parent try and changes only what is given' do
      kase = cases(:case_with_two_tries)
      parent = kase.tries.find_by(try_number: kase.last_try_number)
      parent.curator_variables.create!(name: 'boost', value: '2')
      parent.curator_variables.create!(name: 'mm', value: '1')
      result = tool('create_try', { case_id: kase.id, query_params: 'q=#$query##&defType=edismax',
                                    curator_vars: { mm: 3 } }, token: token_for(joey))
      try = kase.tries.find_by(try_number: result['try_number'])

      assert_equal parent.try_number + 1, try.try_number
      assert_equal try.try_number, kase.reload.last_try_number
      assert_equal 'q=#$query##&defType=edismax', try.query_params
      assert_equal parent.search_endpoint_id, try.search_endpoint_id
      assert_equal parent, try.parent
      assert_equal parent.curator_vars_map[:boost], try.curator_vars_map[:boost]
      assert_in_delta 3.0, try.curator_vars_map[:mm].to_f
      assert_equal try.try_number, tool('list_tries', { case_id: kase.id, limit: 1 }, token: token_for(joey)).first['try_number']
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
        result = tool('run_case_evaluation', { case_id: kase.id }, token: token_for(joey))

        assert_equal kase.last_try_number, result['try_number']
        # Snapshots of earlier runs are not this run's: the poll hint only accepts later ids.
        assert_equal kase.snapshots.maximum(:id).to_i, result['after_snapshot_id']
      end

      assert_no_enqueued_jobs(only: RunCaseEvaluationJob) do
        assert call_tool('run_case_evaluation', { case_id: kase.id }, token: token_for(matt))['isError']
      end
    end

    test 'create_search_endpoint makes an endpoint create_try can use' do
      result = tool('create_search_endpoint', { name: 'MCP ES', search_engine: 'es', api_method: 'POST',
                                                endpoint_url: 'http://es:9200/idx/_search' }, token: token_for(joey))
      endpoint = SearchEndpoint.find(result['id'])

      assert_equal joey, endpoint.owner
      assert_includes joey.search_endpoints_involved_with, endpoint
      assert call_tool('create_search_endpoint', { name: 'x', search_engine: 'es', api_method: 'POST', endpoint_url: '' },
                       token: token_for(joey))['isError']
    end

    test 'create_book copies the scorer scale' do
      scorer = scorers(:communal_scorer)
      book = tool('create_book', { name: 'MCP book', scorer_id: scorer.id }, token: token_for(doug))

      assert_equal doug.id, book['owner_id']
      assert_equal scorer.scale, Book.find(book['id']).scale
    end
  end
end
