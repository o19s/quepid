# frozen_string_literal: true

class CreateQueryTool < ApplicationMCPTool
  description 'Add a query to a case; returns the existing query when the text is already there'
  property :case_id, type: 'integer', required: true
  property :query_text, type: 'string', required: true
  property :information_need, type: 'string'
  property :notes, type: 'string'
  property :options, type: 'object', description: 'per-query options, e.g. values for #$qOption.<name>## in the try'

  def perform
    kase = find_case(case_id)
    text = query_text.strip
    existing = kase.queries.find_by(query_text: text)
    return respond(query_json(existing)) if existing

    query = kase.queries.create!(query_text: text, information_need: information_need, notes: notes,
                                 options: options)
    kase.save
    track { Analytics::Tracker.track_query_created_event current_user, query }
    respond query_json(query)
  end
end
