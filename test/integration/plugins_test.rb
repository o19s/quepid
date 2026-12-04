# frozen_string_literal: true

require 'test_helper'

# The plugin contract end to end, through the test plugin in test/plugins/quepid-dummy_plugin
# (docs/plugins.md): mounting, the Quepid layout, navigation, enable/disable and API-key auth.
class PluginsTest < ActionDispatch::IntegrationTest
  let(:user) { users(:random) }

  test 'the test plugins are registered' do
    assert_predicate Quepid::Plugins.find('dummy'), :pages?
    assert_not_predicate Quepid::Plugins.find('dummy_api'), :pages?
    assert_equal 'quepid-dummy_plugin', Quepid::Plugins.find('dummy').gem_name
  end

  test 'a plugin page needs a login' do
    get '/plugins/dummy'

    assert_redirected_to '/sessions/new'
  end

  test 'a plugin page renders in the Quepid layout with the user\'s cases' do
    login_user_for_integration_test user
    get '/plugins/dummy'

    assert_response :success
    assert_select '#dummy-plugin-cases li', count: user.cases_involved_with.count
    assert_select '#dummy-plugin-home[href="/plugins/dummy/"]'
    # Quepid's own links still point at Quepid, not into the engine.
    assert_select '.sidebar a[aria-label="Dashboard"][href="/"]'
    assert_select '.sidebar a[aria-label="Relevancy Cases"][href="/cases"]'
    assert_select '.sidebar a.active[aria-label="Dummy Plugin"][href="/plugins/dummy"]'
    assert_select 'body[data-quepid-root-url="http://www.example.com"]'
  end

  test 'plugins with pages are in the sidebar and the small-screen menu, endpoint-only ones are not' do
    login_user_for_integration_test user
    get '/cases'

    assert_select '.sidebar a[aria-label="Dummy Plugin"]:not(.active)'
    assert_select 'li.d-lg-none a[href="/plugins/dummy"]', text: 'Dummy Plugin'
    assert_select 'a[href="/plugins/dummy_api"]', count: 0
  end

  test 'a disabled plugin answers 404 and leaves the navigation, without a restart' do
    login_user_for_integration_test user
    PluginSetting.create!(name: 'dummy', enabled: false)

    get '/plugins/dummy'
    assert_response :not_found

    get '/cases'
    assert_select 'a[href="/plugins/dummy"]', count: 0

    PluginSetting.find_by!(name: 'dummy').update!(enabled: true)
    get '/plugins/dummy'
    assert_response :success
  end

  test 'an endpoint-only plugin authenticates with a Quepid API key' do
    key = ApiKey.create!(user: user, token: SecureRandom.hex)

    get '/plugins/dummy_api'
    assert_response :unauthorized

    get '/plugins/dummy_api', headers: { 'Authorization' => 'Bearer nope' }
    assert_response :unauthorized

    get '/plugins/dummy_api', headers: { 'Authorization' => "Bearer #{key.token_digest}" }
    assert_response :success
    assert_equal user.cases_involved_with.pluck(:case_name).sort, response.parsed_body['cases'].sort

    PluginSetting.create!(name: 'dummy_api', enabled: false)
    get '/plugins/dummy_api', headers: { 'Authorization' => "Bearer #{key.token_digest}" }
    assert_response :not_found
  end

  test 'a plugin search engine is offered to the wizard with its mapper code and logo' do
    login_user_for_integration_test user
    get '/api/mapper_based_search_engines'

    assert_response :success
    engine = response.parsed_body['mapper_based_search_engines'].find { |e| 'dummy_engine' == e['id'] }
    assert_equal 'Dummy Engine', engine['name']
    assert_includes engine['mapper_code'], 'numberOfResultsMapper'

    get '/images/dummy_engine.png'
    assert_response :success

    PluginSetting.create!(name: 'dummy', enabled: false)
    get '/api/mapper_based_search_engines'
    assert(response.parsed_body['mapper_based_search_engines'].none? { |e| 'dummy_engine' == e['id'] })
  end

  test 'an endpoint made from a plugin search engine keeps its mapper code when the plugin is disabled' do
    preset = MapperBasedSearchEngine.find('dummy_engine')
    endpoint = SearchEndpoint.create!(owner: user, search_engine: 'searchapi', endpoint_url: preset.search_url,
                                      api_method: 'GET', mapper_based_search_engine_id: preset.id,
                                      mapper_code: preset.mapper_code)
    assert_equal 'Dummy Engine', endpoint.mapper_based_search_engine.name

    PluginSetting.create!(name: 'dummy', enabled: false)

    assert_nil endpoint.reload.mapper_based_search_engine
    assert_includes endpoint.mapper_code, 'docsMapper'
  end
end
