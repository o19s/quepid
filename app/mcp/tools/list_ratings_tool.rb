# frozen_string_literal: true

class ListRatingsTool < ApplicationMCPTool
  description "The case's ratings of documents for one query"
  read_only
  property :query_id, type: 'integer', required: true
  property :limit, type: 'integer', description: "default #{DEFAULT_LIMIT}, at most #{MAX_LIMIT}"

  def perform
    respond(find_query(query_id).ratings.order(rating: :desc).limit(capped_limit)
                                .map { |r| r.as_json(only: [ :doc_id, :rating, :user_id, :updated_at ]) })
  end
end
