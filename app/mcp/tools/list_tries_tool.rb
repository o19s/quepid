# frozen_string_literal: true

class ListTriesTool < ApplicationMCPTool
  description 'The tries (tuning iterations) of a case, newest first, with their settings'
  read_only
  property :case_id, type: 'integer', required: true
  limit_property

  def perform
    tries = find_case(case_id).tries.includes(:curator_variables).order(try_number: :desc).limit(capped_limit)
    parent_numbers = Try.where(id: tries.filter_map(&:parent_id)).pluck(:id, :try_number).to_h
    respond(tries.map { |try| try_json(try, parent_numbers[try.parent_id]) })
  end
end
