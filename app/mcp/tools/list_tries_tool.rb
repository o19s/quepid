# frozen_string_literal: true

class ListTriesTool < ApplicationMCPTool
  description 'The tries (tuning iterations) of a case, newest first, with their settings'
  read_only
  property :case_id, type: 'integer', required: true
  property :limit, type: 'integer', description: "default #{DEFAULT_LIMIT}, at most #{MAX_LIMIT}"

  def perform
    tries = find_case(case_id).tries.includes(:curator_variables).order(try_number: :desc).limit(capped_limit)
    respond(tries.map { |try| try_json(try) })
  end
end
