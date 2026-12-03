# frozen_string_literal: true

class GetSnapshotScoresTool < ApplicationMCPTool
  description 'Per-query scores of a snapshot. number_of_results counts the documents fetched ' \
              "(at most the try's rows), not total hits; response_status is the search engine's HTTP status."
  read_only
  property :snapshot_id, type: 'integer', required: true

  def perform
    rows = find_snapshot(snapshot_id).snapshot_queries.includes(:query).map do |sq|
      { query_id: sq.query_id, query_text: sq.query&.query_text, score: sq.score,
        number_of_results: sq.number_of_results, response_status: sq.response_status }
    end
    respond rows
  end
end
