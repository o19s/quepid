# frozen_string_literal: true

# MCP server (gem actionmcp) for AI agents and MCP clients. Tools, prompts and the
# API-key gateway live in app/mcp/. See docs/mcp_server.md.
#
# Disabled unless MCP_SERVER=true: the endpoint is only mounted (config/routes.rb)
# and ApplicationGateway only authenticates requests when the flag is set.
Rails.application.config.x.mcp_server_enabled = 'true'.casecmp?(ENV.fetch('MCP_SERVER', 'false').strip)

Rails.application.config.action_mcp.tap do |c|
  c.name = 'quepid'
  # Sessions in the database (action_mcp_sessions), so every Puma worker sees them.
  c.session_store_type = :active_record
  c.server_instructions = <<~TXT
    Quepid is a search relevance testing tool. This server gives you the Quepid data the
    API key's owner can see in Quepid itself, through list_* and get_* tools, plus tools to
    create and change cases, queries, ratings, books, tries and search endpoints, and to run
    a case against a try in the background (run_case_evaluation, then poll list_snapshots).

    A case holds queries; a try is one configuration (query template, fields, rows, search
    endpoint) of the case; a snapshot is a stored, scored run of the case's queries against a
    try. Quepid has two parallel judgement worlds that are easy to confuse: a CASE holds
    queries and ratings; a BOOK holds query/doc pairs and judgements. A case may draw on a
    book, but they are different data. Never mix them without saying which side you used.

    owner_id and user_id identify a person but cannot be resolved to a name here: report them
    as ids. Everything is already scoped to what the key's owner can see (owned, or shared
    with one of their teams): "not found" means not shared with you, not that it does not exist.
  TXT
end

Rails.application.config.to_prepare do
  # Ahoy hooks every controller, and its visit tracking asks Devise for a session user.
  # MCP calls have none: their events are recorded per tool (ApplicationMCPTool#track).
  ActionMCP::ApplicationController.skip_before_action :track_ahoy_visit, raise: false
  ActionMCP::ApplicationController.skip_around_action :set_ahoy_request_store, raise: false
end
