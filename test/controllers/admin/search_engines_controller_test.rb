# frozen_string_literal: true

require 'test_helper'

module Admin
  class SearchEnginesControllerTest < ActionDispatch::IntegrationTest
    cover 'Admin::SearchEnginesController*'

    def switch_postgres_search value
      patch admin_search_engines_path, params: { app_setting: { postgresql_enabled: value } }
    end

    def capture_log
      io = StringIO.new
      logger = ActiveSupport::Logger.new(io)
      Rails.logger.broadcast_to(logger)
      yield
      io.string
    ensure
      Rails.logger.stop_broadcasting_to(logger)
    end

    test 'an admin turns PostgreSQL search off and on' do
      login_user_for_integration_test users(:doug)

      get admin_search_engines_path
      assert_select '.admin-sidebar a.active[href=?]', admin_search_engines_path, text: 'Search Engines'
      assert_select 'form[data-turbo-confirm] input#postgresql_enabled[checked]'

      log = capture_log { switch_postgres_search 'false' }
      assert_includes log, %([app_settings] changed {"postgresql_enabled" => false} by user #{users(:doug).id} <doug@example.com>)
      assert_response :see_other
      assert_redirected_to admin_search_engines_path
      assert_equal 'PostgreSQL search turned off.', flash[:notice]
      assert_not PostgresSearchService.enabled?

      switch_postgres_search 'true'
      assert_predicate PostgresSearchService, :enabled?
      assert_equal 1, AppSetting.count
    end

    test 'PostgreSQL search is off until an admin turns it on' do
      AppSetting.delete_all
      login_user_for_integration_test users(:doug)

      assert_not PostgresSearchService.enabled?
      get admin_search_engines_path
      assert_select 'form[data-turbo-confirm^="Turn on PostgreSQL"][data-turbo-confirm-style=primary] input#postgresql_enabled:not([checked])'

      switch_postgres_search 'true'
      assert_predicate PostgresSearchService, :enabled?
    end

    test 'Qdrant is on by default and an admin can turn it off' do
      AppSetting.delete_all
      login_user_for_integration_test users(:doug)

      get admin_search_engines_path
      assert_select 'form[data-turbo-confirm^="Turn off Qdrant"]:not([data-turbo-confirm-style]) input#qdrant_enabled[checked]'

      patch admin_search_engines_path, params: { app_setting: { qdrant_enabled: 'false' } }

      get api_mapper_based_search_engines_path
      enabled = response.parsed_body['mapper_based_search_engines'].to_h { |engine| engine.values_at('id', 'enabled') }
      assert_equal({ 'vespa' => true, 'qdrant' => false, 'postgresql' => false }, enabled)
    end

    test 'every engine has a switch, all on by default except PostgreSQL' do
      AppSetting.delete_all
      login_user_for_integration_test users(:doug)

      get admin_search_engines_path
      AppSetting.search_engines.each_key do |id|
        assert_select "input##{id}_enabled#{'[checked]' unless 'postgresql' == id}", { count: 1 }, id
      end

      patch admin_search_engines_path, params: { app_setting: { solr_enabled: 'false', searchapi_enabled: 'false' } }

      get new_search_endpoint_path
      assert_select '#search_endpoint_search_engine option[value=solr]', count: 0
      assert_select '#search_endpoint_search_engine option[value=es]'
      get search_endpoints_path
      assert_select 'a[href=?]', new_mapper_wizard_path, count: 0
    end

    test 'endpoints of an engine that is off are listed as turned off' do
      login_user_for_integration_test users(:doug)
      endpoint = SearchEndpoint.create!(name: 'Off', owner: users(:doug), search_engine: 'solr', api_method: 'GET',
                                        endpoint_url: 'http://solr.quepidapp.com:8983/solr/statedecoded/select')

      get search_endpoint_path(endpoint)
      assert_select '.badge', text: 'Turned off', count: 0

      AppSetting.current.update!(solr_enabled: false, searchapi_enabled: false)

      get search_endpoint_path(endpoint)
      assert_select '.badge', text: 'Turned off'
      get search_endpoints_path
      assert_select '.badge', text: 'Turned off'
      get api_search_endpoint_path(endpoint)
      assert_not response.parsed_body.fetch('enabled')

      get edit_search_endpoint_path(endpoint)
      assert_select '.badge', text: 'Turned off'
      get clone_search_endpoint_path(endpoint)
      assert_redirected_to search_endpoints_path
      assert_includes flash[:alert], SearchEngine::TURNED_OFF_MESSAGE
      assert_no_difference 'SearchEndpoint.count' do
        post search_endpoints_path, params: { search_endpoint: endpoint.slice(:search_engine, :api_method, :endpoint_url) }
      end
      assert_response :unprocessable_content

      get new_mapper_wizard_path
      assert_redirected_to search_endpoints_path
      post mapper_wizard_fetch_html_path('new'), as: :json
      assert_response :forbidden
    end

    test 'the new endpoint form explains an empty engine list' do
      login_user_for_integration_test users(:doug)
      AppSetting.current.update!(SearchEngine::LABELS.keys.index_with(false).transform_keys { |id| "#{id}_enabled" })

      get new_search_endpoint_path
      assert_select '.alert', text: /Every search engine this form supports is turned off/
    end

    test 'a non-administrator cannot change it' do
      login_user_for_integration_test users(:random)

      get admin_search_engines_path
      assert_redirected_to root_path

      switch_postgres_search 'false'
      assert_redirected_to root_path
      assert_predicate PostgresSearchService, :enabled?
    end
  end
end
