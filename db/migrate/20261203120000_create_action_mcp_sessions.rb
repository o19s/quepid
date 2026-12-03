# frozen_string_literal: true

# Session store of the MCP server (gem actionmcp, see config/initializers/action_mcp.rb).
# Same tables as the gem's own migration, minus its JSON column defaults: MySQL rejects
# defaults on JSON columns, and ActionMCP::Session fills its registries before create.
class CreateActionMCPSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :action_mcp_sessions, id: :string do |t|
      t.string :role, null: false, default: 'server'
      t.string :status, null: false, default: 'pre_initialize'
      t.datetime :ended_at
      t.string :protocol_version
      t.json :server_capabilities
      t.json :client_capabilities
      t.json :server_info
      t.json :client_info
      t.boolean :initialized, null: false, default: false
      t.integer :messages_count, null: false, default: 0
      t.json :tool_registry
      t.json :prompt_registry
      t.json :resource_registry
      t.json :consents
      t.json :session_data
      t.timestamps
    end

    create_table :action_mcp_session_messages do |t|
      t.references :session, null: false, type: :string,
                             foreign_key: { to_table: :action_mcp_sessions, on_delete: :cascade }
      t.string :direction, null: false, default: 'client'
      t.string :message_type, null: false
      t.string :jsonrpc_id
      t.json :message_json
      t.boolean :is_ping, null: false, default: false
      t.boolean :request_acknowledged, null: false, default: false
      t.boolean :request_cancelled, null: false, default: false
      t.timestamps
    end

    create_table :action_mcp_session_subscriptions do |t|
      t.references :session, null: false, type: :string,
                             foreign_key: { to_table: :action_mcp_sessions, on_delete: :cascade }
      t.string :uri, null: false
      t.datetime :last_notification_at
      t.timestamps
    end

    create_table :action_mcp_session_tasks, id: :string do |t|
      t.references :session, null: false, type: :string,
                             foreign_key: { to_table: :action_mcp_sessions, on_delete: :cascade }
      t.string :status, null: false, default: 'working'
      t.string :status_message
      t.string :request_method
      t.string :request_name
      t.json :request_params
      t.json :result_payload
      t.integer :ttl
      t.integer :poll_interval
      t.datetime :last_updated_at, null: false
      t.json :continuation_state
      t.integer :progress_percent
      t.string :progress_message
      t.datetime :last_step_at
      t.timestamps

      t.index :status
      t.index [ :session_id, :status ]
      t.index :created_at
    end
  end
end
