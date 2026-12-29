# frozen_string_literal: true

module Admin
  class SearchEnginesController < Admin::AdminController
    # GET /admin/search_engines
    def show
      @app_setting = AppSetting.current
    end

    # PATCH /admin/search_engines
    def update
      engines = AppSetting.search_engines
      columns = engines.keys.map { |id| AppSetting.enabled_column(id) }
      setting = AppSetting.current
      setting.update!(params.expect(app_setting: columns.map(&:to_sym)))

      changes = setting.saved_changes.slice(*columns).transform_values(&:last)
      Rails.logger.info("[app_settings] changed #{changes} by user #{current_user.id} <#{current_user.email}>")
      notice = engines.filter_map do |id, name|
        on = changes[AppSetting.enabled_column(id)]
        "#{name} turned #{on ? 'on' : 'off'}." unless on.nil?
      end
      redirect_to admin_search_engines_path, notice: notice.join(' ').presence, status: :see_other
    end
  end
end
