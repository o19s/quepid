# frozen_string_literal: true

class ListRatingsTool < ApplicationMCPTool
  description "The case's ratings of documents for one query"
  read_only
  property :query_id, type: 'integer', required: true
  limit_property

  def perform
    respond(find_query(query_id).ratings.order(rating: :desc).limit(capped_limit)
                                .map { |r| rating_json(r) })
  end
end
