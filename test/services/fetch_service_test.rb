# frozen_string_literal: true

require 'test_helper'

class FetchServiceTest < ActiveSupport::TestCase
  # Simple struct for mocking search endpoints in tests
  MockEndpoint = Struct.new(:search_engine, keyword_init: true)
  # Need to make the url.
  # Need to understand the hTTP verb, GET, POST, JSONP
  # Need to send the url with each query, swapping in the template.
  # Need to also send the body with the qOptions as appropirate.
  # Need to understand if it worked or not.
  # Need to store the results as a snapshot.
  #  - Need ot use the snapshot structure to manage the lifecycle of the runs.
  #

  let(:try_with_headers)      { tries(:try_with_headers) }
  let(:case_with_ratings)     { cases(:random_case) }
  let(:search_endpoint)       { search_endpoints(:try_with_headers) }
  let(:options) do
    {
      debug_mode:     false,
      snapshot_limit: 3,
    }
  end

  setup do
    body = File.read(Rails.root.join('test/fixtures/files/solr_statedecoded_response.json'))

    faraday_headers = {
      'Accept'          => '*/*',
      'Accept-Encoding' => 'gzip;q=1.0,deflate;q=0.6,identity;q=0.3',
      'Content-Type'    => 'application/json',
      'User-Agent'      => /Faraday/,
    }

    # for_case_queries_case try with First Query (default field_spec).
    stub_request(:get, 'http://test.com/solr/tmdb/select?debug=true&debug.explain.structured=true&fl=id,title&q=First%20Query&rows=10&wt=json')
      .with(headers: faraday_headers).to_return(status: 200, body: body)

    # for_case_queries_case try with First Query and a custom field_spec.
    stub_request(:get, 'http://test.com/solr/tmdb/select?debug=true&debug.explain.structured=true&fl=id,title,img_500x500,name,brand,product_type&q=First%20Query&rows=10&wt=json')
      .with(headers: faraday_headers).to_return(status: 200, body: body)

    # es_try_with_curator_vars try with First Query (Elasticsearch POST body).
    stub_request(:post, 'http://test.com:9200/tmdb/_search')
      .with(
        body:    { 'query' => { 'multi_match' => { 'fields' => 'title, overview', 'query' => 'First Query', 'tie_breaker' => '1' } } },
        headers: faraday_headers
      )
      .to_return(status: 200, body: body)

    # blowup_query returns 404 to exercise the error path.
    stub_request(:get, 'http://test.com/solr/tmdb/select?debug=true&debug.explain.structured=true&fl=id,title&q=BLOWUP_QUERY&rows=10&wt=json')
      .with(headers: faraday_headers).to_return(status: 404, body: '')
  end

  describe 'Creating an appropriate search query from Quepid data' do
    let(:acase)         { cases(:queries_case) }
    let(:atry)          { tries(:for_case_queries_case) }
    let(:es_try_with_curator_vars) { tries(:es_try_with_curator_vars) }
    let(:try_with_headers) { tries(:try_with_headers) }
    let(:first_query) { queries(:first_query) }
    let(:blowup_query) { queries(:blowup_query) }

    it 'handles appending rows count defined by try' do
      fetch_service = FetchService.new options

      fetch_service.send(:build_get_params, atry.args, first_query)
      # Rows is added in execute_get_request, so we test the full request works
      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end

    it 'handles appending fl definition defined by try' do
      fetch_service = FetchService.new options

      # Field spec is processed in execute_get_request
      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end

    it 'handles appending fl definition defined by try 2' do
      fetch_service = FetchService.new options
      atry.field_spec = 'id:id, title:title, thumb:img_500x500, name, brand, product_type'

      # Field spec is processed in execute_get_request
      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end

    it 'creates a GET request' do
      fetch_service = FetchService.new options
      response = fetch_service.make_request(atry, first_query)
      assert_not_nil response
      assert_equal 200, response.status
    end

    it 'works with custom headers and JSONP' do
      fetch_service = FetchService.new options
      response = fetch_service.make_request(try_with_headers, first_query)
      assert_not_nil response
      assert_equal 200, response.status
    end

    it 'creates a POST request' do
      fetch_service = FetchService.new options
      response = fetch_service.make_request(es_try_with_curator_vars, first_query)
      assert_not_nil response
      assert_equal 200, response.status
    end

    it 'handles a failed search request' do
      fetch_service = FetchService.new options
      response = fetch_service.make_request(atry, blowup_query)
      assert_not_nil response
      assert_equal 404, response.status
    end

    it 'handles a missing search_endpoint' do
      fetch_service = FetchService.new options
      atry.search_endpoint = nil
      response = fetch_service.make_request(atry, blowup_query)
      assert_not_nil response
      assert_equal 400, response.status
    end
  end

  describe 'AUTO api_method (mapper-based search engines, e.g. Vespa)' do
    let(:atry) { tries(:for_case_queries_case) }
    let(:first_query) { queries(:first_query) }

    it 'treats AUTO as POST when normalizing the HTTP verb' do
      fetch_service = FetchService.new options
      assert_equal :post, fetch_service.send(:normalize_http_verb, 'AUTO')
    end

    it 'POSTs a JSON query_params try even when its endpoint is AUTO' do
      fetch_service = FetchService.new options
      atry.search_endpoint.api_method = 'AUTO'
      atry.query_params = '{"q": "#$query##"}'
      stub_request(:post, 'http://test.com/solr/tmdb/select').to_return(status: 200, body: '{}')

      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end

    it 'POSTs a bare-text query_params try when its endpoint is AUTO' do
      fetch_service = FetchService.new options
      atry.search_endpoint.api_method = 'AUTO'
      # atry.query_params is already bare text ('q=#$query##') via the fixture.
      stub_request(:post, 'http://test.com/solr/tmdb/select').to_return(status: 200, body: '{}')

      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end

    it 'substitutes the real query text into a bare-YQL body, not the literal placeholder' do
      fetch_service = FetchService.new options
      atry.search_endpoint.api_method = 'AUTO'
      atry.search_endpoint.search_engine = 'searchapi'
      atry.search_endpoint.mapper_based_search_engine_id = 'vespa'
      atry.query_params = 'select * from movies where title contains "#$query##"'

      stub_request(:post, 'http://test.com/solr/tmdb/select')
        .with(body: { 'yql' => 'select * from movies where title contains "First Query"' })
        .to_return(status: 200, body: '{}')

      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end
  end

  describe 'Qdrant mapper-based endpoint' do
    let(:atry) { tries(:for_case_queries_case) }
    let(:first_query) { queries(:first_query) }

    before do
      atry.search_endpoint.api_method = 'POST'
      atry.search_endpoint.search_engine = 'searchapi'
      atry.search_endpoint.mapper_based_search_engine_id = 'qdrant'
      atry.search_endpoint.mapper_code = MapperBasedSearchEngine.find('qdrant').mapper_code
    end

    it 'preserves an explicit limit already baked into query_params over number_of_rows' do
      fetch_service = FetchService.new options
      atry.number_of_rows = 37
      atry.query_params = '{"query": {"nearest": {"text": "#$query##"}}, "limit": 10}'

      # requestArgsMapper leaves an existing "limit" alone - this is what lets
      # ratedDocsQueryParamsMapper's own explicit limit (sized to the rated-doc count, not
      # the page size) survive the same request-building pipeline. See qdrant.js.
      stub_request(:post, 'http://test.com/solr/tmdb/select')
        .with(body: hash_including('limit' => 10))
        .to_return(status: 200, body: '{}')

      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end

    it 'adds limit even when query_params has none at all' do
      fetch_service = FetchService.new options
      atry.number_of_rows = 5
      atry.query_params = '{"query": {"nearest": {"text": "#$query##"}}}'

      stub_request(:post, 'http://test.com/solr/tmdb/select')
        .with(body: hash_including('limit' => 5))
        .to_return(status: 200, body: '{}')

      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end

    it "still runs the saved mapper's requestArgsMapper when its preset is gone, e.g. a disabled plugin" do
      fetch_service = FetchService.new options
      atry.search_endpoint.mapper_based_search_engine_id = 'disabled_plugin_engine'
      atry.number_of_rows = 5
      atry.query_params = '{"query": {"nearest": {"text": "#$query##"}}}'

      stub_request(:post, 'http://test.com/solr/tmdb/select')
        .with(body: hash_including('limit' => 5))
        .to_return(status: 200, body: '{}')

      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end

    it 'does not inject limit for a mapper with no requestArgsMapper, e.g. Vespa' do
      fetch_service = FetchService.new options
      atry.search_endpoint.mapper_based_search_engine_id = 'vespa'
      atry.search_endpoint.mapper_code = MapperBasedSearchEngine.find('vespa').mapper_code
      atry.query_params = 'select * from movies where title contains "#$query##"'

      stub_request(:post, 'http://test.com/solr/tmdb/select')
        .with(body: { 'yql' => 'select * from movies where title contains "First Query"' })
        .to_return(status: 200, body: '{}')

      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end
  end

  describe 'Solr JSON Query DSL' do
    let(:atry) { tries(:for_case_queries_case) }
    let(:first_query) { queries(:first_query) }

    it 'POSTs a JSON body even though the endpoint is configured for GET' do
      fetch_service = FetchService.new options
      atry.query_params = '{"query": "title:#$query##"}'
      # atry.search_endpoint.api_method is GET via the fixture - Try#resolved_api_method
      # forces POST for JSON query_params regardless.

      stub_request(:post, 'http://test.com/solr/tmdb/select')
        .with(body: { 'query' => 'title:First Query' })
        .to_return(status: 200, body: '{}')

      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end

    it 'still GETs a classic bare-text Solr query' do
      fetch_service = FetchService.new options
      # atry.query_params is already bare text ('q=#$query##') via the fixture.

      response = fetch_service.make_request(atry, first_query)
      assert_equal 200, response.status
    end
  end

  describe 'templates using the query\'s vector (#$qOption.query_vec##)' do
    let(:fetch_service) { FetchService.new options }
    let(:vector) { [ 0.25, -0.5, 1.0 ] }

    it 'sends the vector as a JSON array in an Elasticsearch knn body' do
      es_try = tries(:es_try_with_curator_vars)
      es_try.update_columns(query_params: '{ "knn": { "field": "vec", "query_vector": "#$qOption.query_vec##", "k": 10 } }')
      query = es_try.case.queries.create!(query_text: 'star wars', options: { 'query_vec' => vector })
      stub = stub_request(:post, 'http://test.com:9200/tmdb/_search')
        .with(body: { 'knn' => { 'field' => 'vec', 'query_vector' => [ 0.25, -0.5, 1 ], 'k' => 10 } })
        .to_return(status: 200, body: '{"hits":{"total":0,"hits":[]}}')

      fetch_service.make_request(es_try, query)

      assert_requested stub
    end

    it 'prints the vector comma-separated inside a Solr knn query, as the browser does' do
      solr_try = tries(:for_case_queries_case)
      solr_try.update_columns(query_params: 'q={!knn f=vec topK=10}[#$qOption.query_vec##]')
      query = solr_try.case.queries.create!(query_text: 'star wars', options: { 'query_vec' => vector })
      stub = stub_request(:get, %r{\Ahttp://test.com/solr/tmdb/select})
        .with(query: hash_including('q' => '{!knn f=vec topK=10}[0.25,-0.5,1]'))
        .to_return(status: 200, body: '{"response":{"numFound":0,"docs":[]}}')

      fetch_service.make_request(solr_try, query)

      assert_requested stub
    end

    it 'takes options from the try when the query has none, the query winning when both do' do
      es_try = tries(:es_try_with_curator_vars)
      es_try.update_columns(query_params: '{ "size": "#$qOption.size##", "label": "#$qOption.label##" }')
      es_try.case.update!(options: { 'size' => 5, 'label' => 'from case' })
      query = es_try.case.queries.create!(query_text: 'star wars', options: { 'label' => 'from query' })
      stub = stub_request(:post, 'http://test.com:9200/tmdb/_search')
        .with(body: { 'size' => 5, 'label' => 'from query' })
        .to_return(status: 200, body: '{"hits":{"total":0,"hits":[]}}')

      fetch_service.make_request(es_try, query)

      assert_requested stub
    end
  end

  describe '#replace_values' do
    it 'substitutes #$query## when it is the entire value (e.g. ES-style templates)' do
      fetch_service = FetchService.new options
      data = { 'query' => '#$query##' }

      result = fetch_service.send(:replace_values, data, 'matrix')

      assert_equal({ 'query' => 'matrix' }, result)
    end

    it 'substitutes #$query## when it is embedded in a longer string (e.g. Vespa YQL)' do
      fetch_service = FetchService.new options
      data = { 'yql' => 'select * from movies where title contains "#$query##" or overview contains "#$query##"' }

      result = fetch_service.send(:replace_values, data, 'matrix')

      assert_equal(
        { 'yql' => 'select * from movies where title contains "matrix" or overview contains "matrix"' },
        result
      )
    end

    it 'treats the replacement text literally, even if it looks like a backreference' do
      fetch_service = FetchService.new options
      data = { 'yql' => 'select * from movies where title contains "#$query##"' }

      result = fetch_service.send(:replace_values, data, '\1 not a backreference')

      assert_equal({ 'yql' => 'select * from movies where title contains "\1 not a backreference"' }, result)
    end
  end

  describe 'Running a fetch cycle produces a snapshot' do
    let(:acase)         { cases(:queries_case) }
    let(:atry)          { tries(:for_case_queries_case) }
    let(:first_query)   { queries(:first_query) }
    let(:second_query)  { queries(:second_query) }

    it 'creates a snapshot when you begin' do
      fetch_service = FetchService.new options
      assert_difference 'acase.snapshots.count' do
        snapshot = fetch_service.begin(acase, atry)
        assert snapshot.name.starts_with?('Fetch [BEGUN]')
      end
    end

    it 'saves a snapshot query for each run' do
      fetch_service = FetchService.new options
      fetch_service.begin(acase, atry)

      docs = [
        { id: 'doc1', explain: { match: true, value: 1.5 } },
        { id: 'doc2', explain: '2' }
      ]

      response_status = 200
      response_body = ''

      assert_difference 'first_query.snapshot_queries.count' do
        snapshot_query = fetch_service.store_query_results first_query, docs, response_status, response_body
        snapshot_query.reload # reload in order to check the underlying data
        assert_equal docs.size, snapshot_query.snapshot_docs.size
        assert_equal response_status, snapshot_query.response_status
        assert_equal({ 'match' => true, 'value' => 1.5 }, JSON.parse(snapshot_query.snapshot_docs.find_by!(doc_id: 'doc1').explain))
      end
    end

    %w[es os].each do |engine|
      it "persists backend document IDs from #{engine} results" do
        fetch_service = FetchService.new options
        fetch_service.begin(acase, atry)
        response_body = {
          hits: {
            hits: [
              { _id: 'backend-1', _source: { id: 'source-1', title: 'First result' } },
              { _id: 'backend-2', _source: { title: 'Second result' } }
            ],
          },
        }.to_json

        docs = fetch_service.public_send("extract_docs_from_response_body_for_#{engine}", response_body)
        snapshot_query = fetch_service.store_query_results(first_query, docs, 200, response_body)
        persisted_docs = snapshot_query.reload.snapshot_docs.order(:position).to_a

        assert_equal %w[backend-1 backend-2], persisted_docs.map(&:doc_id)
        assert_equal [ 1, 2 ], persisted_docs.map(&:position)
        assert_equal({ 'id' => 'source-1', 'title' => 'First result' }, JSON.parse(persisted_docs.first.fields))
        assert_equal({ 'title' => 'Second result' }, JSON.parse(persisted_docs.second.fields))
        assert_equal 2, snapshot_query.number_of_results
        assert_equal 200, snapshot_query.response_status
      end
    end

    it 'returns the exact row and web request for each repeated query run' do
      fetch_service = FetchService.new(options.merge(track_web_requests: true))
      fetch_service.begin(acase, atry)

      first = fetch_service.store_query_results(first_query, [ { id: 'original' } ], 200, 'first response')
      second = fetch_service.store_query_results(first_query, [], 503, 'second response', error: 'unavailable')

      assert_not_equal first.id, second.id
      assert_equal [ 'original' ], first.reload.snapshot_docs.pluck(:doc_id)
      assert_empty second.snapshot_docs
      assert_equal 1, first.number_of_results
      assert_equal 0, second.number_of_results
      assert_equal 503, second.response_status
      assert_equal 'unavailable', second.error
      assert_equal 'first response', first.web_request.response
      assert_equal 'second response', second.web_request.response
    end

    it 'limits how many snapshots you can have when completed' do
      fetch_service = FetchService.new options
      assert_difference 'acase.snapshots.count', 6 do
        6.times do
          fetch_service.begin(acase, atry)
        end
      end

      assert_operator acase.snapshots.count, :>, options[:snapshot_limit]

      snapshot = fetch_service.begin(acase, atry)

      fetch_service.complete

      assert snapshot.name.starts_with?('Fetch [COMPLETED]')

      assert_equal options[:snapshot_limit], acase.snapshots.count
    end

    it 'does not delete the snapshot in progress when other snapshots were created after it' do
      fetch_service = FetchService.new options
      fetch_service.begin(acase, atry)
      3.times { FetchService.new(options).begin(acase, atry) }
      mine = fetch_service.begin(acase, atry)
      4.times { FetchService.new(options).begin(acase, atry) }

      fetch_service.complete

      assert Snapshot.exists?(mine.id)
      assert mine.reload.name.starts_with?('Fetch [COMPLETED]')
      assert_equal options[:snapshot_limit], acase.snapshots.count
    end

    it 'filters out special Haystack Rating Party snapshots used by Jupyterlite notebooks' do
      fetch_service = FetchService.new options

      kase = Case.create(id: FetchService::HAYSTACK_PUBLIC_CASE, case_name: 'Haystack Case')
      kase.save!

      assert_difference 'kase.snapshots.count', 2 do
        FetchService::SPECIAL_SNAPSHOTS_TO_PRESERVE.each do |snapshot_id|
          kase.snapshots.create(id: snapshot_id)
        end
      end

      kase.snapshots.create

      filtered_snapshots = fetch_service.filter_haystack_special_snapshot(kase.snapshots)
      filtered_snapshot_ids = filtered_snapshots.map(&:id)
      FetchService::SPECIAL_SNAPSHOTS_TO_PRESERVE.each do |snapshot_id|
        assert_not_includes filtered_snapshot_ids, snapshot_id
      end
    end

    it 'preserves web_requests for only the most recent snapshot' do
      fetch_service = FetchService.new options

      2.times do
        snapshot = fetch_service.begin(acase, atry)
        sq = snapshot.snapshot_queries.create
        sq.web_request = WebRequest.create
        sq.save!
        assert_predicate sq.web_request, :persisted?
      end

      fetch_service.delete_extra_web_requests acase
      ordered_snapshots = acase.snapshots.order(created_at: :desc)
      assert_not_nil ordered_snapshots.first.snapshot_queries.first.web_request
      assert_nil ordered_snapshots.second.snapshot_queries.first.web_request
    end
  end

  describe 'parsing a response' do
    it 'lets you create a response' do
      response = Faraday::Response.new(status: 200)
      assert_equal 200, response.status
    end
  end

  describe 'Extracting snapshot_docs' do
    let(:asnapshot) { snapshots(:a_snapshot) }
    let(:snapshot_query) { snapshot_queries(:first_snapshot_query) }

    it 'lets you extract from raw solr dump' do
      mock_solr_response_body = <<~HEREDOC
        {
          "responseHeader":{
            "zkConnected":true,
            "status":0,
            "QTime":0,
            "params":{
              "q":"milk",
              "tie":"1.0",
              "pf":"title"}},
          "response":{"numFound":1,"start":0,"numFoundExact":true,"docs":[
              {
                "id":"10139",
                "title":["Milk"],
                "title_idioms":["Milk"],
                "text_all":["Milk",
                  "The true story of Harvey Milk, the first openly gay man ever elected to public office. In San Francisco in the late 1970s, Harvey Milk becomes an activist for gay rights and inspires others to join him in his fight for equal rights that should be available to all Americans.",
                  "Never blend in.",
                  "Gus Van Sant",
                  "Sean Penn",
                  "Drama"],
                "overview":["The true story of Harvey Milk, the first openly gay man ever elected to public office. In San Francisco in the late 1970s, Harvey Milk becomes an activist for gay rights and inspires others to join him in his fight for equal rights that should be available to all Americans."],
                "release_date":"2008-11-05T00:00:00Z",
                "vote_average":7.3,
                "vote_count":1345,
                "_version_":1798800449303740416}]
          },
          "debug":{
              "rawquerystring":"milk",
              "querystring":"milk",
              "parsedquery":"+DisjunctionMaxQuery((text_all:milk)~1.0) () FunctionQuery(float(vote_average))",
              "parsedquery_toString":"+(text_all:milk)~1.0 () float(vote_average)",
              "explain":{
                "10139":{
                  "match":true,
                  "value":13.647848
                }
              }
          }
        }
      HEREDOC

      response_body = mock_solr_response_body
      fetch_service = FetchService.new options
      docs = fetch_service.extract_docs_from_response_body_for_solr response_body
      assert_equal 1, docs.count

      doc = docs.first
      assert_equal '10139', doc[:id]
      assert_not_nil doc[:explain]
      assert_nothing_raised { JSON.parse(doc[:explain]) }

      expected_explain = { match: true, value: 13.647848 }

      assert_equal expected_explain, JSON.parse(doc[:explain], symbolize_names: true)

      assert_equal 8, doc[:fields].keys.count
      assert_equal 1345, doc[:fields]['vote_count']
      assert_equal 6, doc[:fields]['text_all'].count
    end

    it 'handles no debug section' do
      mock_solr_response_body = <<~HEREDOC
        {
          "responseHeader":{},
          "response":{"docs":[
              {
                "id":"10139",
                "title":["Milk"],#{'             '}
                "title_idioms":["Milk"],#{'              '}
                "text_all":["Milk",
                  "The true story of Harvey Milk, the first openly gay man ever elected to public office. In San Francisco in the late 1970s, Harvey Milk becomes an activist for gay rights and inspires others to join him in his fight for equal rights that should be available to all Americans.",
                  "Never blend in.",
                  "Gus Van Sant",
                  "Sean Penn",#{'                '}
                  "Drama"],
                "overview":["The true story of Harvey Milk, the first openly gay man ever elected to public office. In San Francisco in the late 1970s, Harvey Milk becomes an activist for gay rights and inspires others to join him in his fight for equal rights that should be available to all Americans."],
                "release_date":"2008-11-05T00:00:00Z",
                "vote_average":7.3,
                "vote_count":1345,
                "_version_":1798800449303740416}]
          }#{'          '}
        }
      HEREDOC

      response_body = mock_solr_response_body
      fetch_service = FetchService.new options
      docs = fetch_service.extract_docs_from_response_body_for_solr response_body
      assert_equal 1, docs.count

      doc = docs.first
      assert_equal '10139', doc[:id]
      assert_nil doc[:explain]
    end

    it 'lets you extract from raw elasticsearch dump' do
      mock_elasticsearch_response_body = <<~HEREDOC
        {
          "hits": {
            "total" : {
                  "value": 2,
                  "relation": "eq"
              },
            "max_score": 1.0,
            "hits": [
              {
                "_index": "statedecoded",
                "_type":  "law",
                "_id":    "l_1",
                "_score": 5.0,
                "_source": {
                  "field":  ["1--field value"],
                  "field1": ["1--field1 value"]
                }
              },
              {
                "_index": "statedecoded",
                "_type":  "law",
                "_id":    "l_2",
                "_score": 3.0,
                "_source": {
                  "field":  ["2--field value"],
                  "field1": ["2--field1 value"]
                }
              }
            ]
          }
        }
      HEREDOC

      response_body = mock_elasticsearch_response_body
      fetch_service = FetchService.new options
      docs = fetch_service.extract_docs_from_response_body_for_es response_body
      assert_equal 2, docs.count

      doc = docs.first
      assert_equal 'l_1', doc[:id]
      assert_nil doc[:explain]
      # assert_nothing_raised { JSON.parse(doc[:explain]) }

      # expected_explain = { match: true, value: 13.647848 }

      # assert_equal expected_explain, JSON.parse(doc[:explain], symbolize_names: true)

      assert_equal 2, doc[:fields].keys.count
      assert_equal [ '1--field value' ], doc[:fields]['field']
      assert_equal [ '1--field1 value' ], doc[:fields]['field1']
    end
  end

  describe 'scoring logic' do
    let(:acase)         { cases(:snapshot_case) }
    let(:atry)          { tries(:for_case_snapshot_case) }

    let(:asnapshot) { snapshots(:a_snapshot) }
    let(:snapshot_query) { snapshot_queries(:first_snapshot_query) }

    it 'runs a score' do
      assert_in_delta(1.0, snapshot_query.score) # before running P@10

      assert_not_nil asnapshot.scorer

      fetch_service = FetchService.new options
      fetch_service.begin acase, atry
      score_data = fetch_service.score_snapshot(asnapshot, atry, nil)
      assert_equal 2, score_data[:queries].size
      assert_in_delta(0.25, score_data[:score])
      assert_nil score_data[:user_id]
      assert_not_nil asnapshot.case.scorer
      assert_equal acase.scorer.id, score_data[:scorer_id]

      snapshot_query.reload
      assert_in_delta(0.5, snapshot_query.score)
    end

    it 'passes doc fields and highest-first best docs to the scorer' do
      snapshot_query.query.ratings.destroy_all
      snapshot_query.query.ratings.create!(doc_id: 'low', rating: 1)
      snapshot_query.query.ratings.create!(doc_id: 'high', rating: 3)
      asnapshot.scorer.update!(code: <<~JS)
        const top = topRatings(2);
        setScore(docAt(0).title === 'title' && top[0] === 3 && top[1] === 1 ? 1 : 0);
      JS

      fetch_service = FetchService.new options
      fetch_service.begin acase, atry
      fetch_service.score_snapshot(asnapshot, atry, nil)

      assert_in_delta(1.0, snapshot_query.reload.score)
    end

    it 'leaves unscored queries out of the case average' do
      asnapshot.scorer.update!(code: 'fail()')

      fetch_service = FetchService.new options
      fetch_service.begin acase, atry
      score_data = fetch_service.score_snapshot(asnapshot, atry, nil)

      assert_in_delta(0.0, score_data[:score])
    end

    it 'leaves queries whose fetch failed unscored and out of the case average' do
      snapshot_query.update!(error: 'Response was not valid JSON')

      fetch_service = FetchService.new options
      fetch_service.begin acase, atry
      score_data = fetch_service.score_snapshot(asnapshot, atry, nil)

      assert_nil score_data[:queries][snapshot_query.query_id][:score]
      assert_in_delta(0.0, score_data[:score]) # only the other, unrated query is left
    end

    it 'keeps a scoreless row, not a 0, when every query in the run failed' do
      previous = acase.scores.create!(score: 0.7, try: atry, updated_at: 1.day.ago)
      fetch_service = FetchService.new options
      fetch_service.begin acase, atry
      acase.queries.each do |query|
        fetch_service.store_query_results(query, [], 200, '<html>', error: 'Response was not valid JSON')
      end

      score = nil
      assert_difference 'acase.scores.count', 1 do
        score = fetch_service.score_run(nil)
      end

      assert_nil score.score
      assert_equal atry, score.try
      assert_equal acase.scorer, score.scorer
      assert_not_equal previous, score
      assert_equal score, acase.reload.last_score # a failed latest run is not hidden
      assert_equal acase.queries.count, fetch_service.errored_queries.count
    end
  end

  describe 'Engine-specific GET parameter handling' do
    let(:acase)         { cases(:queries_case) }
    let(:atry)          { tries(:for_case_queries_case) }
    let(:first_query)   { queries(:first_query) }

    describe 'Solr parameters' do
      it 'adds Solr-specific parameters for Solr endpoints' do
        fetch_service = FetchService.new options
        atry.search_endpoint

        params = {}
        result = fetch_service.send(:add_solr_params, atry, params)

        assert_equal 'true', result['debug']
        assert_equal 'true', result['debug.explain.structured']
        assert_equal 'json', result['wt']
        assert_equal '10', result['rows']
      end

      it 'adds field list when field_spec is present' do
        fetch_service = FetchService.new options
        atry.field_spec = 'id:id, title:title'

        params = {}
        result = fetch_service.send(:add_solr_params, atry, params)

        assert_equal 'id,title', result['fl']
      end

      it 'handles field_spec with colons correctly' do
        fetch_service = FetchService.new options
        atry.field_spec = 'id:id, title:title, thumb:img_500x500, name, brand'

        params = {}
        result = fetch_service.send(:add_solr_params, atry, params)

        assert_equal 'id,title,img_500x500,name,brand', result['fl']
      end

      it 'does not add fl parameter when field_spec is blank' do
        fetch_service = FetchService.new options
        atry.field_spec = nil

        params = {}
        result = fetch_service.send(:add_solr_params, atry, params)

        assert_nil result['fl']
      end
    end

    describe 'Elasticsearch parameters' do
      it 'adds Elasticsearch-specific parameters' do
        fetch_service = FetchService.new options
        atry.number_of_rows = 25

        params = {}
        result = fetch_service.send(:add_elasticsearch_params, atry, params)

        assert_equal '25', result['size']
        assert_nil result['debug']  # Should not have Solr params
        assert_nil result['wt']
      end
    end

    describe 'OpenSearch parameters' do
      it 'delegates to Elasticsearch parameters' do
        fetch_service = FetchService.new options
        atry.number_of_rows = 15

        params = {}
        result = fetch_service.send(:add_opensearch_params, atry, params)

        assert_equal '15', result['size']
      end
    end

    describe 'Engine dispatcher' do
      it 'routes to Solr params for Solr endpoints' do
        fetch_service = FetchService.new options
        endpoint = atry.search_endpoint
        assert_equal 'solr', endpoint.search_engine

        params = {}
        result = fetch_service.send(:add_engine_specific_params, endpoint, atry, params)

        assert_equal 'true', result['debug']
        assert_equal 'json', result['wt']
      end

      it 'routes to Elasticsearch params for ES endpoints' do
        fetch_service = FetchService.new options
        es_try = tries(:es_try_with_curator_vars)
        endpoint = es_try.search_endpoint
        assert_equal 'es', endpoint.search_engine

        params = {}
        result = fetch_service.send(:add_engine_specific_params, endpoint, es_try, params)

        assert_equal '10', result['size']
        assert_nil result['debug']  # Solr params should not be present
        assert_nil result['wt']
      end

      it 'returns params unchanged for SearchAPI endpoints' do
        fetch_service = FetchService.new options

        # Create a mock SearchAPI endpoint
        endpoint = MockEndpoint.new(search_engine: 'searchapi')
        custom_params = { 'custom_param' => 'value' }

        result = fetch_service.send(:add_engine_specific_params, endpoint, atry, custom_params)

        assert_equal 'value', result['custom_param']
        assert_nil result['debug']  # Should not add Solr params
        assert_nil result['size']   # Should not add ES params
      end

      it 'returns params unchanged for unknown engines' do
        fetch_service = FetchService.new options

        # Create a mock unknown endpoint
        endpoint = MockEndpoint.new(search_engine: 'unknown_engine')
        custom_params = { 'my_param' => 'my_value' }

        result = fetch_service.send(:add_engine_specific_params, endpoint, atry, custom_params)

        assert_equal 'my_value', result['my_param']
        assert_nil result['debug']
        assert_nil result['size']
      end
    end

    describe 'Parameter isolation' do
      it 'ensures Solr parameters do not leak to Elasticsearch requests' do
        fetch_service = FetchService.new options
        es_try = tries(:es_try_with_curator_vars)
        endpoint = es_try.search_endpoint

        params = {}
        result = fetch_service.send(:add_engine_specific_params, endpoint, es_try, params)

        # Verify ES param is present
        assert_equal '10', result['size']

        # Verify Solr params are NOT present
        assert_nil result['debug'], 'Solr debug param should not be present for ES'
        assert_nil result['debug.explain.structured'], 'Solr explain param should not be present for ES'
        assert_nil result['wt'], 'Solr wt param should not be present for ES'
        assert_nil result['fl'], 'Solr fl param should not be present for ES'
      end
    end
  end

  describe 'Web request tracking' do
    let(:acase)       { cases(:queries_case) }
    let(:atry)        { tries(:for_case_queries_case) }
    let(:first_query) { queries(:first_query) }

    it 'skips web request creation when track_web_requests is false (default)' do
      fetch_service = FetchService.new options
      fetch_service.begin(acase, atry)

      docs = []
      response_status = 200
      response_body = '{"response":{"docs":[]}}'

      assert_no_difference 'WebRequest.count' do
        fetch_service.store_query_results(first_query, docs, response_status, response_body)
      end
    end

    it 'creates web requests when track_web_requests is true' do
      options_no_tracking = options.merge(track_web_requests: true)
      fetch_service = FetchService.new options_no_tracking

      fetch_service.begin(acase, atry)

      docs = []
      response_status = 200
      response_body = '{"response":{"docs":[]}}'

      assert_difference 'WebRequest.count' do
        fetch_service.store_query_results(first_query, docs, response_status, response_body)
      end
    end
  end
end
