# frozen_string_literal: true

class ListScorersTool < ApplicationMCPTool
  description 'The scorers (metrics) you can use; the name gives metric and depth, e.g. nDCG@10'
  read_only

  def perform
    respond(current_user.scorers_involved_with.order(:name)
                        .map { |s| s.as_json(only: [ :id, :name, :scale, :scale_with_labels, :communal, :owner_id ]) })
  end
end
