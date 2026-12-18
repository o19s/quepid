# frozen_string_literal: true

class UnarchiveCaseTool < ApplicationMCPTool
  description 'Restore an archived case'
  property :case_id, type: 'integer', required: true

  def perform
    kase = current_user.cases.find_by(id: case_id) or raise Error, "Case #{case_id} not found"
    kase.update!(archived: false)
    respond case_json(kase)
  end
end
