# frozen_string_literal: true

# Authenticates every MCP request (gem actionmcp) with the same API keys as the REST API:
# `Authorization: Bearer <key>`, see ApiKeyAuthenticatable. Tools get the key's owner as
# current_user. Failure is HTTP 401.
class ApplicationGateway < ActionMCP::Gateway
  class ApiKeyIdentifier < ActionMCP::GatewayIdentifier
    identifier :user
    authenticates :api_key

    def resolve
      # The endpoint is only mounted when the flag is on; this also covers a flag turned off at runtime.
      raise Unauthorized, 'MCP server is disabled' unless Rails.application.config.x.mcp_server_enabled

      token = extract_bearer_token.to_s.strip
      user = token.present? && ApiKey.find_by(token_digest: token)&.user
      raise Unauthorized, 'Invalid API key' if !user || user.locked?

      user
    end
  end

  identified_by ApiKeyIdentifier

  # The HTTP request, for the Ahoy tracker of ApplicationMCPTool#track.
  attr_reader :request
end
