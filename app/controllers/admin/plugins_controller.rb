# frozen_string_literal: true

module Admin
  # Installed plugins (Quepid::Plugins) and their on/off switch. Installing and
  # removing a plugin is a bundle change; see docs/plugins.md.
  class PluginsController < Admin::AdminController
    def index
      @plugins = Quepid::Plugins.installed
      @settings = PluginSetting.all.index_by(&:name)
      @uninstalled = @settings.values.reject { |setting| Quepid::Plugins.find(setting.name) }
    end

    def update
      name = params.expect(:name)
      raise ActiveRecord::RecordNotFound unless Quepid::Plugins.find(name)

      enabled = ActiveModel::Type::Boolean.new.cast(params.expect(:enabled))
      PluginSetting.find_or_initialize_by(name: name).update!(enabled: enabled)
      redirect_to admin_plugins_path, notice: "Plugin #{name} #{enabled ? 'enabled' : 'disabled'}.", status: :see_other
    end

    # Only the setting of a plugin that is no longer installed.
    def destroy
      name = params.expect(:name)
      redirect_to admin_plugins_path, alert: "Plugin #{name} is installed.", status: :see_other and return if Quepid::Plugins.find(name)

      PluginSetting.find_by!(name: name).destroy
      redirect_to admin_plugins_path, status: :see_other
    end
  end
end
