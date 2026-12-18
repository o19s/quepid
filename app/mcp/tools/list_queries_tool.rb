# frozen_string_literal: true

class ListQueriesTool < ApplicationMCPTool
  description 'The queries of a case, in case order'
  read_only
  property :case_id, type: 'integer', required: true
  property :limit, type: 'integer', description: "default #{DEFAULT_LIMIT}, at most #{MAX_LIMIT}"

  def perform
    respond(find_case(case_id).queries.order(:arranged_at).limit(capped_limit).map { |query| query_json(query) })
  end
end
