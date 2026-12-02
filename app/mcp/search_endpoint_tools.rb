# frozen_string_literal: true

class SearchEndpointTools < QuepidToolset
  # Same reach as POST /api/v1/search_endpoints with an API key. No credentials, headers or
  # mapper code: those stay in the Quepid UI, matching what search_endpoint hides.
  tool :create_search_endpoint, writes: true, description: 'Create a search endpoint owned by you, for use in tries' do
    param :name, :string, required: true
    param :search_engine, :string, required: true, desc: 'solr, es, os, vespa, algolia, searchapi, ...'
    param :endpoint_url, :string, required: true, desc: 'as the Quepid server reaches it, for background runs'
    param :api_method, :string, required: true, desc: 'GET, POST or JSONP'
    param :proxy_requests, :boolean
    param :team_id, :integer, desc: 'share the endpoint with this team'
  end

  def create_search_endpoint team_id: nil, **attributes
    endpoint = SearchEndpoint.new(attributes.compact)
    endpoint.owner = current_user
    if team_id
      team = current_user.teams.find_by(id: team_id) or raise "Team #{team_id} not found"
      endpoint.teams << team
    end
    save! endpoint
    endpoint.as_json(only: [ :id, :name, :search_engine, :endpoint_url, :api_method, :proxy_requests, :owner_id ])
  end
end
