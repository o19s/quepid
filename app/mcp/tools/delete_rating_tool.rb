# frozen_string_literal: true

class DeleteRatingTool < ApplicationMCPTool
  description 'Remove the rating of one document for a query'
  destructive
  property :query_id, type: 'integer', required: true
  property :doc_id, type: 'string', required: true

  def perform
    query = find_query(query_id)
    record = query.ratings.find_by(doc_id: doc_id) or raise Error, "No rating for #{doc_id} on query #{query_id}"
    record.delete
    track { Analytics::Tracker.track_rating_deleted_event current_user, record }
    respond query_id: query.id, doc_id: doc_id, deleted: true
  end
end
