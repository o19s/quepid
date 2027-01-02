# frozen_string_literal: true

class GetSnapshotScoresTool < ApplicationMCPTool
  description 'Per-query scores of a snapshot. number_of_results counts the documents fetched ' \
              "(at most the try's rows), not total hits; response_status is the search engine's HTTP status."
  read_only
  property :snapshot_id, type: 'integer', required: true

  def perform
    rows = find_snapshot(snapshot_id).snapshot_queries.left_joins(:query)
      .pluck(:query_id, 'queries.query_text', :score, :number_of_results, :response_status)
    respond(rows.map do |query_id, query_text, score, results, status|
      { query_id: query_id, query_text: query_text, score: score, number_of_results: results, response_status: status }
    end)
  end
end
