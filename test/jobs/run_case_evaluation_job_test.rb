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
end
