# frozen_string_literal: true

# == Schema Information
#
# Table name: plugin_settings
#
#  id         :bigint           not null, primary key
#  enabled    :boolean          default(TRUE), not null
#  name       :string(191)      not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#
# Indexes
#
#  index_plugin_settings_on_name  (name) UNIQUE
#
# An administrator's on/off switch for one installed plugin (Quepid::Plugins).
# A plugin with no row is enabled.
class PluginSetting < ApplicationRecord
  validates :name, presence: true, uniqueness: true, length: { maximum: 191 }
end
