# frozen_string_literal: true

require 'faraday'
require 'faraday/follow_redirects'

class RunCaseEvaluationJob < ApplicationJob
  queue_as :bulk_processing

  # for now let's minimize simultaneous jobs, but we can wait a long time before running them.
  limits_concurrency to: 2, key: 'RunCaseEvaluationJob', duration: 12.hours

  # Raised when no query got a usable response, so the run had nothing to score. Failing
  # the job records the run in Solid Queue (admin/jobs) rather than letting it pass as done.
  class EvaluationFailed < StandardError; end

  ANNOTATION_SOURCE = 'Case evaluation'

  # Each failed connection can take the full open timeout (10s), so once this many queries in
  # a row can't reach the endpoint, the rest are recorded as skipped instead of each waiting
  # out its own timeout.
  CONNECTION_FAILURES_BEFORE_SKIPPING = 3

  def perform acase, atry, user: nil
    @case = acase
    @fetch_service = initialize_fetch_service
    @fetch_service.begin(acase, atry)

    process_case_queries(acase, atry)

    score = @fetch_service.score_run(user)
    query_count = acase.queries.count
    errored_queries = @fetch_service.errored_queries.to_a
    annotate_failed_queries(score, errored_queries, query_count, user)

    @fetch_service.complete

    raise_if_every_query_failed(errored_queries, query_count)
    broadcast_completion_notifications(acase, query_count, errored_queries.size)
  rescue StandardError => e
    broadcast_failure_notifications(acase, query_count, e)
    raise
  end

  private

  # Failed queries shouldn't pass for a clean run. Mark the run's score with an
  # annotation, which stays on the case's score history (and the dashboard sparkline) for
  # runs nobody watched, like the nightly ones. When every query failed, the score is the
  # scoreless row FetchService#score_run keeps for exactly this.
  def annotate_failed_queries score, errored_queries, query_count, user
    return if score.nil? || errored_queries.empty? || score.annotation.present?

    author = user || @case.owner
    return if author.nil?

    annotation = Annotation.create!(
      user:    author,
      source:  ANNOTATION_SOURCE,
      message: failure_summary(errored_queries, query_count)
    )
    score.update!(annotation: annotation)
  end

  def failure_summary errored_queries, query_count
    first_error = errored_queries.first.error.truncate(200)
    if errored_queries.size < query_count
      "#{errored_queries.size} of #{query_count} queries failed and were left out of this score. " \
        "First error: #{first_error}"
    else
      "All #{query_count} queries failed, so this run has no score. First error: #{first_error}"
    end
  end

  def raise_if_every_query_failed errored_queries, query_count
    return if errored_queries.empty? || errored_queries.size < query_count

    raise EvaluationFailed, failure_summary(errored_queries, query_count)
  end

  def initialize_fetch_service
    options = {
      fake_mode:      false,
      debug_mode:     false,
      snapshot_limit: 10,
    }

    FetchService.new(options)
  end

  def process_case_queries acase, atry
    query_count = acase.queries.count
    @consecutive_connection_failures = 0

    acase.queries.each_with_index do |query, counter|
      process_single_query(query, atry)
      broadcast_progress_notifications(acase, query, query_count, counter)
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
    # Error pages are often HTML; keep their text, not their markup.
    detail = Rails::HTML5::FullSanitizer.new.sanitize(response_body.to_s).squish.truncate(150)
    "Search engine returned HTTP #{response_code}#{": #{detail}" if detail.present?}"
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

  def broadcast_progress_notifications acase, query, query_count, counter
    broadcast_general_notification(query, query_count, counter)
    broadcast_case_specific_notification(acase, query, query_count, counter)
  end

  def broadcast_completion_notifications acase, query_count, errored_count
    outcome = { errored_count: errored_count }
    broadcast_general_notification(nil, query_count, -1, **outcome)
    broadcast_case_specific_notification(acase, nil, query_count, -1, **outcome)
  end

  # Best effort: a failure to broadcast must not hide the error that ended the run.
  def broadcast_failure_notifications acase, query_count, error
    outcome = { failure: error.message.truncate(300) }
    broadcast_general_notification(nil, query_count, -1, **outcome)
    broadcast_case_specific_notification(acase, nil, query_count, -1, **outcome)
  rescue StandardError => e
    Rails.logger.error("RunCaseEvaluationJob could not broadcast its failure: #{e.message}")
  end

  def broadcast_general_notification query, query_count, counter, **outcome
    ProgressBroadcaster.render(
      @case,
      target:  'notifications',
      partial: 'admin/run_case/notification',
      locals:  { query: query, query_count: query_count, counter: counter, **outcome }
    )
  end

  def broadcast_case_specific_notification acase, query, query_count, counter, **outcome
    ProgressBroadcaster.render(
      @case,
      target:  "notifications-case-#{acase.id}",
      partial: 'admin/run_case/notification_case',
      locals:  { acase: acase, query: query, query_count: query_count, counter: counter, **outcome }
    )
  end
end
