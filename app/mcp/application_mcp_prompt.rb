# frozen_string_literal: true

# Base of the MCP prompts in app/mcp/prompts/: each serves one playbook from
# app/mcp/skills/quepid/<name>/SKILL.md (minus its front matter) as a prompt.
class ApplicationMCPPrompt < ActionMCP::Prompt
  abstract!

  def self.skill name
    prompt_name name
    path = Rails.root.join('app/mcp/skills/quepid', name, 'SKILL.md')
    front_matter, body = path.read.delete_prefix("---\n").split("\n---\n", 2)
    description YAML.safe_load(front_matter)['description']
    define_method(:perform) { render text: body.strip }
  end
end
