# frozen_string_literal: true

no_endpoint ||= false

json.args           try.args
json.curator_vars   try.curator_vars_map
json.escape_query   try.escape_query
json.field_spec     try.field_spec
json.name           try.name
json.number_of_rows try.number_of_rows
json.query_params   try.query_params
json.search_endpoint_id try.search_endpoint&.id
json.endpoint_name  try.search_endpoint&.fullname
json.custom_headers try.search_endpoint&.custom_headers
json.api_method     try.resolved_api_method
json.json_query_params try.json_query_params?
json.search_engine try.search_endpoint&.search_engine
json.mapper_based_search_engine_id try.search_endpoint&.mapper_based_search_engine_id
json.mapper_based_search_engine_name try.search_endpoint&.mapper_based_search_engine&.name
json.mapper_based_search_engine_supports_pagination try.search_endpoint&.mapper_based_search_engine&.supports_pagination
json.mapper_based_search_engine_pagination_hits_param try.search_endpoint&.mapper_based_search_engine&.pagination_hits_param
json.mapper_based_search_engine_pagination_offset_param try.search_endpoint&.mapper_based_search_engine&.pagination_offset_param
json.mapper_based_search_engine_supports_rated_docs_lookup try.search_endpoint&.mapper_based_search_engine&.supports_rated_docs_lookup
json.mapper_based_search_engine_supports_direct_document_lookup try.search_endpoint&.mapper_based_search_engine&.supports_direct_document_lookup
json.search_url try.search_endpoint&.endpoint_url
json.basic_auth_credential try.search_endpoint&.api_basic_auth_credential
json.mapper_code    try.search_endpoint&.mapper_code
json.proxy_requests try.search_endpoint&.proxy_requests
json.endpoint_archived try.search_endpoint&.archived
json.endpoint_enabled try.search_endpoint&.search_engine_enabled?
json.requests_per_minute try.search_endpoint&.requests_per_minute

# json.search_endpoint_options  try.search_endpoint&.options
# json.case_options             try.case&.options

json.options try.options

json.try_number try.try_number
if !no_endpoint && try.search_endpoint.present?
  json.search_endpoint do
    json.partial! 'api/v1/search_endpoints/search_endpoint', search_endpoint: try.search_endpoint
  end
end
