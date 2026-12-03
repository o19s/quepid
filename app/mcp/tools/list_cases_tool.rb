# frozen_string_literal: true

class ListCasesTool < ApplicationMCPTool
  description 'Your cases (owned or shared with your teams), most recently updated first'
  read_only
  property :archived, type: 'boolean', default: false, description: 'true lists the archived cases instead'
  property :limit, type: 'integer', description: "default #{DEFAULT_LIMIT}, at most #{MAX_LIMIT}"

  def perform
    cases = current_user.cases_involved_with.where(archived: archived).order(updated_at: :desc).limit(capped_limit)
    counts = Query.where(case_id: cases.map(&:id)).group(:case_id).count
    respond(cases.map { |kase| case_json(kase).merge('query_count' => counts.fetch(kase.id, 0)) })
  end
end
