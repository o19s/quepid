# frozen_string_literal: true

# A snapshot is a stored, scored run of a case. A server run (run_case_evaluation) is named
# "Fetch [BEGUN]" / "[PREPARE_SCORE]" / "[CHECKING ...]" while running, "Fetch [COMPLETED]" when done.
class ListSnapshotsTool < ApplicationMCPTool
  description 'The snapshots (stored, scored runs) of a case, newest first'
  read_only
  property :case_id, type: 'integer', required: true
  property :try_number, type: 'integer', description: 'only the runs of this try'
  property :limit, type: 'integer', description: "default #{DEFAULT_LIMIT}, at most #{MAX_LIMIT}"

  def perform
    kase = find_case(case_id)
    snapshots = kase.snapshots.includes(:try).order(id: :desc).limit(capped_limit)
    snapshots = snapshots.where(try: find_try(kase, try_number)) if try_number
    respond(snapshots.map do |s|
      s.as_json(only: [ :id, :name, :scorer_id, :created_at ]).merge('try_number' => s.try&.try_number)
    end)
  end
end
