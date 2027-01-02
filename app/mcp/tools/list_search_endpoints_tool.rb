# frozen_string_literal: true

class ListSearchEndpointsTool < ApplicationMCPTool
  description 'The search endpoints you can use in tries'
  read_only

  def perform
    respond(current_user.search_endpoints_involved_with.order(:name).map { |e| search_endpoint_json(e) })
  end
end
