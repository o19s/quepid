# frozen_string_literal: true

module Admin
  class SearchEnginesController < Admin::AdminController
    # GET /admin/search_engines
    def show
      @app_setting = AppSetting.current
    end

    # PATCH /admin/search_engines
    def update
      setting = AppSetting.current
      setting.update!(params.expect(app_setting: AppSetting.search_engines.keys.map { |id| :"#{id}_enabled" }))

      changes = setting.saved_changes.slice(*AppSetting.search_engines.keys.map { |id| "#{id}_enabled" }).transform_values(&:last)
      Rails.logger.info("[app_settings] changed #{changes} by user #{current_user.id} <#{current_user.email}>")
      notice = changes.map { |column, on| "#{AppSetting.search_engines[column.delete_suffix('_enabled')]} turned #{on ? 'on' : 'off'}." }
      redirect_to admin_search_engines_path, notice: notice.join(' ').presence, status: :see_other
    end
  end
end
