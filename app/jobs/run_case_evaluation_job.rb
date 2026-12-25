# frozen_string_literal: true

require 'faraday'
require 'faraday/follow_redirects'

class RunCaseEvaluationJob < ApplicationJob
  queue_as :bulk_processing

  # for now let's minimize simultaneous jobs, but we can wait a long time before running them.
  limits_concurrency to: 2, key: 'RunCaseEvaluationJob', duration: FetchService::ABANDONED_AFTER

  # Raised when no query got a usable response, so the run had nothing to score. Failing
  # the job records the run in Solid Queue (admin/jobs) rather than letting it pass as done.
  class EvaluationFailed < StandardError; end

  ANNOTATION_SOURCE = 'Case evaluation'

  # Each failed connection can take the full open timeout (10s), so once this many queries in
  # a row can't reach the endpoint, the rest are recorded as skipped instead of each waiting
  # out its own timeout.
  CONNECTION_FAILURES_BEFORE_SKIPPING = 3

  # Error pages are often HTML; their text, not their markup, goes in the query's error.
  HTML_SANITIZER = Rails::HTML5::FullSanitizer.new

  # How a run's queries failed: how many, the first error, and whether all of them did
  # (as FetchService decided when it chose between a score and a scoreless row).
  RunFailures = Data.define(:errored, :first_error, :all)

  def perform acase, atry, user: nil
    @case = acase
    @fetch_service = initialize_fetch_service
    query_count = acase.queries.count
    @fetch_service.begin(acase, atry)

    process_case_queries(acase, atry, query_count)

    score = @fetch_service.score_run(user)
    failures = run_failures
    annotate_failed_queries(score, failures, query_count, user)

    @fetch_service.complete

    raise EvaluationFailed, failure_summary(failures, query_count) if failures.all

    broadcast_notifications(acase, nil, query_count, -1, errored_count: failures.errored)
  rescue StandardError => e
    mark_snapshot_failed # @fetch_service is nil if FetchService.new itself raised
    broadcast_failure_notifications(acase, query_count, e)
    raise
  end

  private

  # Don't leave the snapshot stuck as 'Fetch [BEGUN]' when the run blows up. Best effort:
  # the database may be what failed, and a cleanup error must not hide the one that ended the run.
  def mark_snapshot_failed
    @fetch_service&.mark_failed
  rescue StandardError => e
    Rails.logger.error("RunCaseEvaluationJob could not mark its snapshot failed: #{e.message}")
  end

  def run_failures
    errored = @fetch_service.errored_queries
    RunFailures.new(errored: errored.count, first_error: errored.pick(:error), all: @fetch_service.every_query_errored?)
  end

  # Failed queries shouldn't pass for a clean run. Mark the run's score with an
  # annotation, which stays on the case's score history (and the dashboard sparkline) for
  # runs nobody watched, like the nightly ones. When every query failed, the score is the
  # scoreless row FetchService#score_run keeps for exactly this.
  def annotate_failed_queries score, failures, query_count, user
    return if score.nil? || failures.errored.zero? || score.annotation.present?

    author = user || @case.owner
    return if author.nil?

    annotation = Annotation.create!(
      user:    author,
      source:  ANNOTATION_SOURCE,
      message: failure_summary(failures, query_count)
    )
    score.update!(annotation: annotation)
  end

  def failure_summary failures, query_count
    first_error = failures.first_error.truncate(200)
    if failures.all
      "All #{failures.errored} queries failed, so this run has no score. First error: #{first_error}"
    else
      "#{failures.errored} of #{query_count} queries failed and were left out of this score. " \
        "First error: #{first_error}"
    end
  end

  def initialize_fetch_service
    options = {
      fake_mode:      false,
      debug_mode:     false,
      snapshot_limit: 10,
    }

    FetchService.new(options)
  end

  def process_case_queries acase, atry, query_count
    @consecutive_connection_failures = 0

    acase.queries.each_with_index do |query, counter|
      process_single_query(query, atry)
      broadcast_notifications(acase, query, query_count, counter)
    end
  end

  # A query that can't be searched (endpoint unreachable, timeout, HTTP error, unreadable
  # body) records its error rather than ending the run or counting as a zero-result query.
  def process_single_query query, atry
    return skip_unreachable_query(query) if endpoint_unreachable?

    response = @fetch_service.make_request(atry, query)
    @consecutive_connection_failures = 0
    response_code = response.status
    response_body = response.body

    docs, error = extract_docs_if_successful(response_code, response_body, atry)

    @fetch_service.store_query_results(query, docs, response_code, response_body, error: error)
  rescue Faraday::Error => e
    @consecutive_connection_failures += 1
    @last_connection_error = e.message
    @fetch_service.store_query_results(query, [], nil, nil, error: "Request failed: #{e.message}")
  end

  def endpoint_unreachable?
    @consecutive_connection_failures >= CONNECTION_FAILURES_BEFORE_SKIPPING
  end

  def skip_unreachable_query query
    @fetch_service.store_query_results(
      query, [], nil, nil,
      error: "Skipped: search endpoint unreachable (#{@last_connection_error})"
    )
  end

  def extract_docs_if_successful response_code, response_body, atry
    return [ [], http_error(response_code, response_body) ] unless 200 == response_code

    search_endpoint = atry.search_endpoint
    extract_docs_based_on_engine(search_endpoint, response_body)
  end

  def http_error response_code, response_body
    detail = body_snippet(response_body)
    "Search engine returned HTTP #{response_code}#{": #{detail}" if detail.present?}"
  end

  # The start of a response body as text, the clue to what an error page or a proxy's
  # {"error":...} was. Only the start is kept, so don't parse or squish a whole body to get it.
  def body_snippet response_body
    HTML_SANITIZER.sanitize(response_body.to_s[0, 2_000]).squish.truncate(150)
  end

  def extract_docs_based_on_engine search_endpoint, response_body
    case search_endpoint.search_engine.to_sym
    when :solr
      [ @fetch_service.extract_docs_from_response_body_for_solr(response_body), nil ]
    when :es
      [ @fetch_service.extract_docs_from_response_body_for_es(response_body), nil ]
    when :os
      [ @fetch_service.extract_docs_from_response_body_for_os(response_body), nil ]

    when :searchapi
      extract_docs_for_searchapi(search_endpoint, response_body)
    else
      raise "Search engine #{search_endpoint.search_engine} is not supported."
    end
  rescue FetchService::UnexpectedResponseShape => e
    # A 200 with JSON of another shape (an empty object, an {"error":...} from a proxy).
    [ [], "#{e.message}: #{body_snippet(response_body)}" ]
  rescue JSON::ParserError => e
    # A 200 that is not JSON (an HTML gateway page, a truncated or empty body)
    # used to abort the whole run. Record it on this query, the way a mapper
    # error already is, so the other queries still get scored.
    [ [], "Response was not valid JSON: #{e.message}" ]
  end

  # A mapper that throws (malformed/unexpected response shape, a bug in the mapper
  # itself, etc.) shouldn't abort the whole evaluation run - record it against this one
  # query's result instead, distinguishable from a legitimate zero-result query.
  def extract_docs_for_searchapi search_endpoint, response_body
    docs = @fetch_service.extract_docs_from_response_body_for_searchapi(
      search_endpoint.mapper_code,
      response_body
    )
    [ docs, nil ]
  rescue V8MapperExecutor::MapperError => e
    [ [], e.message ]
  end

  # Best effort: a failure to broadcast must not hide the error that ended the run.
  def broadcast_failure_notifications acase, query_count, error
    broadcast_notifications(acase, nil, query_count, -1, failure: error.message.truncate(300))
  rescue StandardError => e
    Rails.logger.error("RunCaseEvaluationJob could not broadcast its failure: #{e.message}")
  end

  # counter is the query's index while running, -1 once the run is over; outcome adds
  # errored_count: on completion or failure: when the run fails.
  def broadcast_notifications acase, query, query_count, counter, **outcome
    locals = { query: query, query_count: query_count, counter: counter, **outcome }
    ProgressBroadcaster.render(
      @case, target: 'notifications', partial: 'admin/run_case/notification', locals: locals
    )
    ProgressBroadcaster.render(
      @case,
      target:  "notifications-case-#{acase.id}",
      partial: 'admin/run_case/notification_case',
      locals:  locals.merge(acase: acase)
    )
  end
end
