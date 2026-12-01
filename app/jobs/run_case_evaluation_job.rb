# frozen_string_literal: true

require 'faraday'
require 'faraday/follow_redirects'

class RunCaseEvaluationJob < ApplicationJob
  queue_as :bulk_processing

  # for now let's minimize simultaneous jobs, but we can wait a long time before running them.
  limits_concurrency to: 2, key: 'RunCaseEvaluationJob', duration: 12.hours

  def perform acase, atry, user: nil
    @case = acase
    @fetch_service = initialize_fetch_service
    @fetch_service.begin(acase, atry)

    process_case_queries(acase, atry)

    @fetch_service.score_run(user)

    broadcast_completion_notifications(acase, acase.queries.count)

    @fetch_service.complete
  end

  private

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

    acase.queries.each_with_index do |query, counter|
      process_single_query(query, atry)
      broadcast_progress_notifications(acase, query, query_count, counter)
    end
  end

  def process_single_query query, atry
    response = @fetch_service.make_request(atry, query)
    response_code = response.status
    response_body = response.body

    docs, error = extract_docs_if_successful(response_code, response_body, atry)

    @fetch_service.store_query_results(query, docs, response_code, response_body, error: error)
  end

  def extract_docs_if_successful response_code, response_body, atry
    return [ [], nil ] unless 200 == response_code

    search_endpoint = atry.search_endpoint
    extract_docs_based_on_engine(search_endpoint, response_body)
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

  def broadcast_completion_notifications acase, query_count
    broadcast_general_notification(nil, query_count, -1)
    broadcast_case_specific_notification(acase, nil, query_count, -1)
  end

  def broadcast_general_notification query, query_count, counter
    ProgressBroadcaster.render(
      @case,
      target:  'notifications',
      partial: 'admin/run_case/notification',
      locals:  { query: query, query_count: query_count, counter: counter }
    )
  end

  def broadcast_case_specific_notification acase, query, query_count, counter
    ProgressBroadcaster.render(
      @case,
      target:  "notifications-case-#{acase.id}",
      partial: 'admin/run_case/notification_case',
      locals:  { acase: acase, query: query, query_count: query_count, counter: counter }
    )
  end
end
