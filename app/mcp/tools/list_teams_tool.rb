# frozen_string_literal: true

class ListTeamsTool < ApplicationMCPTool
  description 'Your teams, for sharing cases, books and search endpoints'
  read_only

  def perform
    respond(current_user.teams.order(:name).map { |team| team.as_json(only: [ :id, :name ]) })
  end
end
