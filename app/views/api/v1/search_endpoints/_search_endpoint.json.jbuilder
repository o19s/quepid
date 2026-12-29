# frozen_string_literal: true

export ||= false

json.name                   search_endpoint.fullname
json.search_endpoint_id     search_endpoint.id unless export
json.endpoint_url           search_endpoint.endpoint_url
json.search_engine          search_endpoint.search_engine
json.mapper_based_search_engine_id search_endpoint.mapper_based_search_engine_id
json.api_method             search_endpoint.api_method
json.custom_headers         search_endpoint.custom_headers
json.basic_auth_credential  search_endpoint.api_basic_auth_credential
json.mapper_code            search_endpoint.mapper_code
json.proxy_requests         search_endpoint.proxy_requests
json.requests_per_minute    search_endpoint.requests_per_minute
json.test_query             search_endpoint.test_query
json.archived               search_endpoint.archived unless export
json.enabled                search_endpoint.search_engine_enabled? unless export

json.options search_endpoint.options if export
