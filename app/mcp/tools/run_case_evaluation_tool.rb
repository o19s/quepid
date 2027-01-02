# frozen_string_literal: true

class RunCaseEvaluationTool < ApplicationMCPTool
  description 'Run every query of a case against a try in the background, storing a scored snapshot'
  property :case_id, type: 'integer', required: true
  property :try_number, type: 'integer', description: 'default: the latest try'

  def perform
    kase = find_case(case_id)
    try = find_try(kase, try_number)
    last_snapshot_id = kase.snapshots.maximum(:id) || 0
    RunCaseEvaluationJob.perform_later kase, try, user: current_user
    respond case_id: kase.id, try_id: try.id, try_number: try.try_number, queued: true,
            after_snapshot_id: last_snapshot_id,
            poll: "list_snapshots with case_id #{kase.id}, try_number #{try.try_number} and limit 1; " \
                  "done when it has an id above #{last_snapshot_id} and is named \"Fetch [COMPLETED]\""
  end
end
