# frozen_string_literal: true

class ListScorersTool < ApplicationMCPTool
  description 'The scorers (metrics) you can use; the name gives metric and depth, e.g. nDCG@10'
  read_only

  def perform
    respond(current_user.scorers_involved_with.order(:name).map { |s| scorer_json(s) })
  end
end
