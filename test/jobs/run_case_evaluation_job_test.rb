# frozen_string_literal: true

require 'test_helper'

class RunCaseEvaluationJobTest < ActiveJob::TestCase
  include Turbo::Broadcastable::TestHelper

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

  test 'a run that raises does not leave its snapshot as Fetch [BEGUN]' do
    acase = cases(:one)
    atry = tries(:one)
    acase.scorer = scorers(:'p@10')
    acase.save!
    atry.search_endpoint = search_endpoints(:edinburgh_uni_search_api)
    atry.save!

    job = RunCaseEvaluationJob.new
    job.define_singleton_method(:process_case_queries) { |*| raise 'boom' }

    assert_raises(RuntimeError) { job.perform(acase, atry) }

    assert_equal ['Fetch [FAILED]'], acase.snapshots.reload.pluck(:name)
  end

  test 'mark_failed does nothing when the snapshot was never saved' do
    service = FetchService.new(snapshot_limit: 3)
    service.instance_variable_set(:@snapshot, Snapshot.new(name: 'Fetch [BEGUN]'))

    assert_nothing_raised { service.mark_failed }
  end

  test 'repeated failed runs keep the snapshot count bounded and do not evict completed snapshots' do
    acase = cases(:one)
    atry = tries(:one)
    acase.scorer = scorers(:'p@10')
    acase.save!
    atry.search_endpoint = search_endpoints(:edinburgh_uni_search_api)
    atry.save!
    acase.snapshots.destroy_all
    3.times { |i| acase.snapshots.create!(name: "Fetch [COMPLETED] #{i}", scorer: acase.scorer, try: atry) }

    14.times do
      job = RunCaseEvaluationJob.new
      job.define_singleton_method(:process_case_queries) { |*| raise 'boom' }
      assert_raises(RuntimeError) { job.perform(acase, atry) }
    end

    names = acase.snapshots.reload.pluck(:name)
    assert_equal 10, names.size
    assert_equal 3, names.count { |n| n.start_with?('Fetch [COMPLETED]') }
    assert_equal 7, names.count('Fetch [FAILED]')
  end

  test 'completing a run prunes failed snapshots before completed ones' do
    acase = cases(:one)
    atry = tries(:one)
    acase.scorer = scorers(:'p@10')
    acase.save!
    acase.snapshots.destroy_all
    3.times { |i| acase.snapshots.create!(name: "Fetch [COMPLETED] #{i}", scorer: acase.scorer, try: atry) }
    9.times { acase.snapshots.create!(name: 'Fetch [FAILED]', scorer: acase.scorer, try: atry) }

    service = FetchService.new
    service.instance_variable_set(:@case, acase)
    service.instance_variable_set(:@snapshot, acase.snapshots.create!(name: 'Fetch [BEGUN]', scorer: acase.scorer, try: atry))
    service.complete

    names = acase.snapshots.reload.pluck(:name)
    assert_equal 10, names.size
    assert_equal 3, names.count { |n| n.start_with?('Fetch [COMPLETED] ') }
    assert_equal 1, names.count('Fetch [COMPLETED]')
    assert_equal 6, names.count('Fetch [FAILED]')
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

    # Every query failed, so the run fails rather than charting a 0. It keeps a scoreless
    # row that carries an annotation saying so.
    assert_difference 'acase.scores.count', 1 do
      assert_raises(RunCaseEvaluationJob::EvaluationFailed) do
        RunCaseEvaluationJob.perform_now(acase, atry)
      end
    end

    assert_scoreless_failed_run acase, 'All 2 queries failed, so this run has no score', 'JavaScript execution error'

    snapshot_queries = acase.snapshots.last.snapshot_queries
    assert_equal 2, snapshot_queries.count

    snapshot_queries.each do |snapshot_query|
      assert_equal 0, snapshot_query.number_of_results
      assert_nil snapshot_query.score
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

    assert_equal 2, acase.queries.count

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

      assert_raises(RunCaseEvaluationJob::EvaluationFailed, engine.to_s) do
        RunCaseEvaluationJob.perform_now(acase, atry)
      end

      snapshot_queries = acase.snapshots.last.snapshot_queries
      assert_equal 2, snapshot_queries.count, engine.to_s

      snapshot_queries.each do |snapshot_query|
        assert_equal 0, snapshot_query.number_of_results, engine.to_s
        assert_includes snapshot_query.error, 'not valid JSON', engine.to_s
      end

      assert_scoreless_failed_run acase, 'All 2 queries failed', 'not valid JSON'
    end
  end

  test 'a run where only some queries fail scores the rest and annotates the score' do
    WebMock.disable_net_connect!(allow_localhost: true)

    acase = cases(:one)
    atry = tries(:one)
    acase.update!(scorer: scorers(:'p@10'))

    stub_request(:get, %r{\Ahttp://test\.com/solr/partial})
      .with(query: hash_including('q' => 'one'))
      .to_return(status: 200, body: '{"response":{"docs":[{"id":"doc1"}]}}',
                 headers: { 'Content-Type' => 'application/json' })
    stub_request(:get, %r{\Ahttp://test\.com/solr/partial})
      .with(query: hash_including('q' => 'two'))
      .to_return(status: 200, body: '<html>gateway timeout</html>', headers: { 'Content-Type' => 'text/html' })
    use_solr_endpoint(atry, 'http://test.com/solr/partial')

    broadcasts = capture_turbo_stream_broadcasts([ acase.owner, :notifications ]) do
      assert_difference 'acase.scores.count', 1 do
        assert_difference 'Annotation.count', 1 do
          RunCaseEvaluationJob.perform_now(acase, atry)
        end
      end
    end

    snapshot_queries = acase.snapshots.last.snapshot_queries.index_by { |sq| sq.query.query_text }
    assert_nil snapshot_queries['one'].error
    assert_not_nil snapshot_queries['one'].score
    assert_includes snapshot_queries['two'].error, 'not valid JSON'
    assert_nil snapshot_queries['two'].score

    score = acase.scores.last_one
    assert_in_delta snapshot_queries['one'].score, score.score

    annotation = score.annotation
    assert_equal acase.owner, annotation.user
    assert_equal RunCaseEvaluationJob::ANNOTATION_SOURCE, annotation.source
    assert_includes annotation.message, '1 of 2 queries failed'
    assert_includes annotation.message, 'not valid JSON'

    case_notices = broadcasts.select { |stream| stream['target'] == "notification-case-#{acase.id}" }
    progress = case_notices[0..1].map { |stream| stream.text.squish }
    assert_equal [ 'Queries Remaining: 2.', 'Queries Remaining: 1.' ], progress
    assert_includes case_notices.last.text.squish, 'completed, but 1 of 2 queries failed'
    assert_includes case_notices.last.to_html, 'alert-warning'
  end

  test 'an unreachable endpoint fails each query, skips the rest after three, and leaves a scoreless annotated run' do
    WebMock.disable_net_connect!(allow_localhost: true)

    acase = cases(:one)
    atry = tries(:one)
    %w[three four five].each { |text| acase.queries.create!(query_text: text) }
    stub_request(:get, %r{\Ahttp://test\.com/solr/down}).to_timeout
    use_solr_endpoint(atry, 'http://test.com/solr/down')

    assert_difference 'acase.scores.count', 1 do
      assert_raises(RunCaseEvaluationJob::EvaluationFailed) { RunCaseEvaluationJob.perform_now(acase, atry) }
    end

    assert_requested :get, %r{\Ahttp://test\.com/solr/down}, times: 3
    errors = acase.snapshots.last.snapshot_queries.map(&:error)
    assert_equal 5, errors.size
    failed = errors.count { |error| error.start_with?('Request failed: ') }
    skipped = errors.count { |error| error.start_with?('Skipped: search endpoint unreachable') }
    assert_equal [ 3, 2 ], [ failed, skipped ]

    assert_scoreless_failed_run acase, 'All 5 queries failed, so this run has no score. First error: Request failed'
  end

  test 'an HTTP error on one query is recorded on it instead of scoring it as zero' do
    WebMock.disable_net_connect!(allow_localhost: true)

    acase = cases(:one)
    atry = tries(:one)
    stub_request(:get, %r{\Ahttp://test\.com/solr/flaky})
      .with(query: hash_including('q' => 'one'))
      .to_return(status: 200, body: '{"response":{"docs":[{"id":"doc1"}]}}',
                 headers: { 'Content-Type' => 'application/json' })
    stub_request(:get, %r{\Ahttp://test\.com/solr/flaky})
      .with(query: hash_including('q' => 'two'))
      .to_return(status: 500, body: '<html><body>Internal Server Error</body></html>')
    use_solr_endpoint(atry, 'http://test.com/solr/flaky')
    acase.update!(scorer: scorers(:'p@10'))

    RunCaseEvaluationJob.perform_now(acase, atry)

    snapshot_queries = acase.snapshots.last.snapshot_queries.index_by { |sq| sq.query.query_text }
    assert_nil snapshot_queries['one'].error
    assert_equal 'Search engine returned HTTP 500: Internal Server Error', snapshot_queries['two'].error
    assert_nil snapshot_queries['two'].score
    assert_includes acase.scores.last_one.annotation.message, '1 of 2 queries failed'
  end

  test 'a run that crashes broadcasts the failure and re-raises' do
    WebMock.disable_net_connect!(allow_localhost: true)

    acase = cases(:one)
    atry = tries(:one)

    # Valid JSON in a shape the Solr extractor doesn't know still raises out of the run.
    stub_request(:get, %r{\Ahttp://test\.com/solr/crash})
      .to_return(status: 200, body: '{"unexpected":"shape"}', headers: { 'Content-Type' => 'application/json' })
    use_solr_endpoint(atry, 'http://test.com/solr/crash')

    broadcasts = capture_turbo_stream_broadcasts([ acase.owner, :notifications ]) do
      assert_raises(NoMethodError) { RunCaseEvaluationJob.perform_now(acase, atry) }
    end

    failures = broadcasts.select { |stream| stream.text.include?('Run Case Job failed') }
    targets = failures.map { |stream| stream['target'] }
    assert_equal %W[notification notification-case-#{acase.id}], targets
    failures.each { |stream| assert_includes stream.to_html, 'alert-danger' }
  end

  private

  # The newest score is the scoreless row of a run where every query failed, annotated by the job.
  def assert_scoreless_failed_run acase, *message_parts
    failed_run = acase.scores.reorder(:id).last
    assert_nil failed_run.score
    assert_equal RunCaseEvaluationJob::ANNOTATION_SOURCE, failed_run.annotation.source
    message_parts.each { |part| assert_includes failed_run.annotation.message, part }
  end

  def use_solr_endpoint atry, url
    atry.update!(
      query_params:    'q=#$query##',
      search_endpoint: SearchEndpoint.create!(name: 'Solr', search_engine: 'solr', endpoint_url: url, api_method: 'GET')
    )
  end
end
