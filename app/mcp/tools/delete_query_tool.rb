# frozen_string_literal: true

class DeleteQueryTool < ApplicationMCPTool
  description 'Delete a query and its ratings from its case'
  destructive
  property :query_id, type: 'integer', required: true

  def perform
    query = find_query(query_id)
    kase = query.case
    query.remove_from_list
    query.destroy
    track { Analytics::Tracker.track_query_deleted_event current_user, query }
    kase.rearrange_queries
    kase.save
    respond query_id: query_id, deleted: true
  end
end
