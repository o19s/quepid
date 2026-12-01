# frozen_string_literal: true

require 'test_helper'

class RunCaseEvaluationJobTest < ActiveJob::TestCase
  test 'job can be run' do
    WebMock.disable_net_connect!(allow_localhost: true)
    stub_request(:get, %r{\Ahttps://search\.ed\.ac\.uk/})
      .to_return(
        status:  200,
        body:    <<~HTML,
          <p class="lead">Found 1 results from all University websites.</p>
          <div class="card card-search">
            <h2 class="card-search-title"><a class="stretched-link" href="https://example.com/result">Example result</a></h2>
          </div>
        HTML
        headers: { 'Content-Type' => 'text/html' }
      )
    acase = cases(:one)
    atry = tries(:one)
    scorer = scorers(:'p@10')
    search_endpoint = search_endpoints(:edinburgh_uni_search_api)

    acase.scorer = scorer
    acase.save!

    atry.search_endpoint = search_endpoint
    atry.save!

    assert_empty acase.snapshots

    assert_difference 'acase.snapshots.count', 1 do
      assert_difference 'acase.scores.count', 1 do
        perform_enqueued_jobs do
          RunCaseEvaluationJob.perform_now(acase, atry)
        end
      end
    end
  end

  test 'job is configured with bulk_processing queue' do
    assert_equal 'bulk_processing', RunCaseEvaluationJob.queue_name
  end

  test 'a mapper that throws records an error on the snapshot query instead of a silent zero-result' do
    WebMock.disable_net_connect!(allow_localhost: true)

    acase = cases(:one)
    atry = tries(:one)
    scorer = scorers(:'p@10')

    # A response shape the mapper doesn't expect (no "root" key), simulating e.g. an
    # error payload or a mismatched schema - realistic conditions for a mapper to throw.
    stub_request(:get, %r{\Ahttp://test\.com/vespa-throws/search})
      .to_return(status: 200, body: '{"unexpected":"shape"}', headers: { 'Content-Type' => 'application/json' })

    search_endpoint = SearchEndpoint.create!(
      name:          'Throws',
      search_engine: 'searchapi',
      endpoint_url:  'http://test.com/vespa-throws/search',
      api_method:    'GET',
      mapper_code:   <<~JS
        numberOfResultsMapper = function(data) {
          return data.root.fields.totalCount;
        }
        docsMapper = function(data) {
          return data.root.children.map(function(child) { return child.fields; });
        }
      JS
    )

    acase.scorer = scorer
    acase.save!

    atry.query_params = 'q=#$query##'
    atry.search_endpoint = search_endpoint
    atry.save!

    assert_equal 2, acase.queries.count

    perform_enqueued_jobs do
      RunCaseEvaluationJob.perform_now(acase, atry)
    end

    snapshot_queries = acase.snapshots.last.snapshot_queries
    assert_equal 2, snapshot_queries.count

    snapshot_queries.each do |snapshot_query|
      assert_equal 0, snapshot_query.number_of_results
      assert_includes snapshot_query.error, 'JavaScript execution error'
    end
  end

  # Sibling of the searchapi mapper rescue: a 200 that is not JSON used to raise
  # JSON::ParserError out of the Solr/ES/OS extractors and abort the whole run.
  test 'a non-JSON Solr, Elasticsearch, or OpenSearch response records an error instead of aborting the run' do
    WebMock.disable_net_connect!(allow_localhost: true)

    acase = cases(:one)
    atry = tries(:one)
    scorer = scorers(:'p@10')

    # Solr authors a query string (GET). Elasticsearch and OpenSearch author JSON,
    # which this batch path always sends as POST.
    engines = {
      solr: { verb: :get, query_params: 'q=#$query##', body: '<html><body>gateway timeout</body></html>' },
      es:   { verb: :post, query_params: '{ "query": { "match": { "text": "#$query##" } } }', body: '{"hits":' },
      os:   { verb: :post, query_params: '{ "query": { "match": { "text": "#$query##" } } }', body: '' },
    }

    engines.each do |engine, spec|
      stub_request(spec[:verb], %r{\Ahttp://test\.com/#{engine}/bad-json})
        .to_return(status: 200, body: spec[:body], headers: { 'Content-Type' => 'text/html' })

      search_endpoint = SearchEndpoint.create!(
        name:          "Bad JSON #{engine}",
        search_engine: engine.to_s,
        endpoint_url:  "http://test.com/#{engine}/bad-json",
        api_method:    'GET'
      )

      acase.scorer = scorer
      acase.save!

      atry.query_params = spec[:query_params]
      atry.search_endpoint = search_endpoint
      atry.save!

      perform_enqueued_jobs do
        RunCaseEvaluationJob.perform_now(acase, atry)
      end

      snapshot_queries = acase.snapshots.last.snapshot_queries
      assert_equal 2, snapshot_queries.count, engine.to_s

      snapshot_queries.each do |snapshot_query|
        assert_equal 0, snapshot_query.number_of_results, engine.to_s
        assert_includes snapshot_query.error, 'not valid JSON', engine.to_s
      end
    end
  end
end
