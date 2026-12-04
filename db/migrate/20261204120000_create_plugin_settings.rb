# frozen_string_literal: true

# Which installed plugins an administrator switched off (docs/plugins.md). A plugin with
# no row is enabled.
class CreatePluginSettings < ActiveRecord::Migration[8.1]
  def change
    create_table :plugin_settings do |t|
      t.string :name, limit: 191, null: false
      t.boolean :enabled, null: false, default: true
      t.timestamps
    end
    add_index :plugin_settings, :name, unique: true, name: 'index_plugin_settings_on_name'
  end
end
