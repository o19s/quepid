# frozen_string_literal: true

class RateDocumentTool < ApplicationMCPTool
  description 'Set the rating of one document for a query (case side)'
  property :query_id, type: 'integer', required: true
  property :doc_id, type: 'string', required: true, description: "the search engine's document id"
  property :rating, type: 'number', required: true, description: "a value on the case scorer's scale"

  def perform
    query = find_query(query_id)
    record = query.ratings.find_or_create_by(doc_id: doc_id)
    record.user = current_user
    record.rating = rating
    record.save!
    track { Analytics::Tracker.track_rating_created_event current_user, record }
    JudgementFromRatingJob.perform_later current_user, record
    respond record.as_json(only: [ :id, :query_id, :doc_id, :rating, :user_id, :updated_at ])
  end
end
