# frozen_string_literal: true

class UpdateQueryTool < ApplicationMCPTool
  description "Change a query's information need, notes or options"
  property :query_id, type: 'integer', required: true
  property :information_need, type: 'string'
  property :notes, type: 'string'
  property :options, type: 'object'

  def perform
    query = find_query(query_id)
    query.information_need = information_need unless information_need.nil?
    query.notes = notes unless notes.nil?
    query.options = options unless options.nil?
    query.save!
    respond query_json(query)
  end
end
