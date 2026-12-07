# frozen_string_literal: true

require 'test_helper'

module Admin
  class PluginsControllerTest < ActionController::TestCase
    let(:admin) { users(:doug) }

    setup do
      @controller = Admin::PluginsController.new
      login_user admin
    end

    test 'index lists installed plugins and settings of uninstalled ones' do
      PluginSetting.create!(name: 'gone', enabled: false)

      get :index

      assert_response :success
      assert_select '#plugin_dummy', text: /Dummy Plugin/
      assert_select '#plugin_dummy', text: /quepid-dummy_plugin/
      assert_select '#plugin_dummy .badge', text: 'Page'
      assert_select '#plugin_dummy .badge', text: 'Search engine'
      assert_select '#plugin_dummy', text: /Dummy Engine/
      assert_select '#plugin_dummy', text: /Quepid tests/
      assert_select '#plugin_dummy a[href="https://github.com/o19s/quepid"]', text: 'Repository'
      assert_select '#plugin_dummy_api .badge', text: 'Headless'
      assert_select '#plugin_setting_gone'
    end

    test 'update disables and enables an installed plugin' do
      patch :update, params: { name: 'dummy', enabled: 'false' }
      assert_redirected_to admin_plugins_path
      assert_not Quepid::Plugins.enabled?('dummy')

      patch :update, params: { name: 'dummy', enabled: 'true' }
      assert Quepid::Plugins.enabled?('dummy')
      assert_equal 1, PluginSetting.where(name: 'dummy').count
    end

    test 'update refuses a plugin that is not installed' do
      patch :update, params: { name: 'gone', enabled: 'false' }

      assert_response :not_found
      assert_not PluginSetting.exists?(name: 'gone')
    end

    test 'destroy deletes the setting of an uninstalled plugin only' do
      PluginSetting.create!(name: 'gone', enabled: false)
      PluginSetting.create!(name: 'dummy', enabled: true)

      delete :destroy, params: { name: 'gone' }
      assert_not PluginSetting.exists?(name: 'gone')

      delete :destroy, params: { name: 'dummy' }
      assert PluginSetting.exists?(name: 'dummy')
    end

    test 'non-administrators are refused' do
      login_user users(:random)

      get :index

      assert_response :redirect
    end
  end
end
