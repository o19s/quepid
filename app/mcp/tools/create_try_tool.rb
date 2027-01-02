# frozen_string_literal: true

class CreateTryTool < ApplicationMCPTool
  description 'Create a try that copies a parent try, changing only the given settings'
  property :case_id, type: 'integer', required: true
  property :parent_try_number, type: 'integer', description: 'try to copy; default: the latest'
  property :name, type: 'string'
  property :query_params, type: 'string', description: 'query template; #$query## is replaced by each query'
  property :field_spec, type: 'string'
  property :number_of_rows, type: 'integer'
  property :escape_query, type: 'boolean'
  property :search_endpoint_id, type:        'integer',
                                description: "an existing search endpoint you can see; default: the parent try's"
  property :curator_vars, type: 'object', description: "values for ##name## variables, merged onto the parent try's"

  def perform
    kase = find_case(case_id)
    parent = find_try(kase, parent_try_number)
    changes = { name: name, query_params: query_params, field_spec: field_spec, number_of_rows: number_of_rows,
                escape_query: escape_query }.compact
    changes[:search_endpoint] = find_search_endpoint(search_endpoint_id) if search_endpoint_id

    try = parent.copy_with(changes, curator_vars: parent.curator_vars_map.merge((curator_vars || {}).to_h.symbolize_keys))
    Analytics::Tracker.track_try_saved_event current_user, try
    respond try_json(try)
  end
end
