# frozen_string_literal: true

class ArchiveCaseTool < ApplicationMCPTool
  description 'Archive a case (hidden in the UI, can be unarchived later)'
  property :case_id, type: 'integer', required: true

  def perform
    kase = find_case(case_id)
    kase.owner = current_user
    kase.mark_archived!
    track { Analytics::Tracker.track_case_archived_event current_user, kase }
    respond case_json(kase)
  end
end
