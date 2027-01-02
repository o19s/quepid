# frozen_string_literal: true

class GetScorerTool < ApplicationMCPTool
  description "One scorer with its code, the JavaScript that turns a query's ratings and results into a score"
  read_only
  property :scorer_id, type: 'integer', required: true

  def perform
    respond scorer_json(find_scorer(scorer_id), code: true)
  end
end
