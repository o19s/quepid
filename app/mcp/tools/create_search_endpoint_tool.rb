# frozen_string_literal: true

# Same reach as POST /api/v1/search_endpoints with an API key. No credentials, headers or
# mapper code: those stay in the Quepid UI.
class CreateSearchEndpointTool < ApplicationMCPTool
  description 'Create a search endpoint owned by you, for use in tries'
  property :name, type: 'string', required: true
  property :search_engine, type: 'string', required: true, description: 'solr, es, os, vespa, algolia, searchapi, ...'
  property :endpoint_url, type: 'string', required: true, description: 'as the Quepid server reaches it, for background runs'
  property :api_method, type: 'string', required: true, description: 'GET, POST or JSONP'
  property :proxy_requests, type: 'boolean'
  property :team_id, type: 'integer', description: 'share the endpoint with this team'

  def perform
    endpoint = SearchEndpoint.new({ name: name, search_engine: search_engine, endpoint_url: endpoint_url,
                                    api_method: api_method, proxy_requests: proxy_requests }.compact)
    endpoint.owner = current_user
    endpoint.teams << find_team(team_id) if team_id
    endpoint.save!
    respond search_endpoint_json(endpoint)
  end
end
