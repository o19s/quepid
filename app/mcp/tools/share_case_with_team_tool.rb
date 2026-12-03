# frozen_string_literal: true

class ShareCaseWithTeamTool < ApplicationMCPTool
  description 'Share a case with one of your teams'
  property :case_id, type: 'integer', required: true
  property :team_id, type: 'integer', required: true

  def perform
    kase = find_case(case_id)
    team = find_team(team_id)
    unless team.cases.exists?(kase.id)
      team.cases << kase
      track { Analytics::Tracker.track_case_shared_event current_user, kase, team }
    end
    respond case_id: kase.id, team_id: team.id, shared: true
  end
end
