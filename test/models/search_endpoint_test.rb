# frozen_string_literal: true

# == Schema Information
#
# Table name: search_endpoints
#
#  id                            :bigint           not null, primary key
#  api_method                    :string(255)
#  archived                      :boolean          default(FALSE)
#  basic_auth_credential         :string(4000)
#  custom_headers                :string(6000)
#  endpoint_url                  :string(500)
#  mapper_code                   :text(65535)
#  name                          :string(255)
#  options                       :json
#  proxy_requests                :boolean          default(FALSE)
#  requests_per_minute           :integer          default(0)
#  search_engine                 :string(50)
#  test_query                    :text(65535)
#  created_at                    :datetime         not null
#  updated_at                    :datetime         not null
#  mapper_based_search_engine_id :string(255)
#  owner_id                      :integer
#
# Indexes
#
#  index_search_endpoints_on_owner_id_and_id  (owner_id,id)
#
require 'test_helper'
require 'support/shared_examples/custom_headers_validatable_examples'
require 'support/shared_examples/json_options_validatable_examples'

class SearchEndpointTest < ActiveSupport::TestCase
  test 'universal proxy validates new and existing endpoints without mutating saved settings' do
    original = Rails.application.config.require_proxy_for_all_search_endpoints
    endpoint = search_endpoints(:first_for_case_with_two_tries)
    endpoint.update!(proxy_requests: false, api_method: 'GET')
    Rails.application.config.require_proxy_for_all_search_endpoints = true

    assert_not endpoint.valid?
    assert_not_empty endpoint.errors[:proxy_requests]
    assert_not endpoint.reload.proxy_requests?
    assert_equal 'GET', endpoint.api_method
    endpoint.proxy_requests = true
    assert_predicate endpoint, :valid?
    endpoint.api_method = 'JSONP'
    assert_not endpoint.valid?
    assert_not_empty endpoint.errors[:api_method]

    new_endpoint = SearchEndpoint.new(search_engine: 'solr', endpoint_url: 'http://example.com/select', api_method: 'GET')
    assert_not new_endpoint.valid?
    new_endpoint.proxy_requests = true
    assert_predicate new_endpoint, :valid?
    Rails.application.config.require_proxy_for_all_search_endpoints = false
    new_endpoint.proxy_requests = false
    assert_predicate new_endpoint, :valid?
  ensure
    Rails.application.config.require_proxy_for_all_search_endpoints = original
  end

  include CustomHeadersValidatableExamples
  include JsonOptionsValidatableExamples

  describe 'full name' do
    it 'requires a search_engine to be defined' do
      endpoint = SearchEndpoint.new endpoint_url: 'http://something'
      assert_not endpoint.valid?
      assert_includes endpoint.errors[:search_engine], "can't be blank"
      assert_equal 'http://something', endpoint.fullname

      endpoint.search_engine = 'solr'
      assert_equal 'Solr http://something', endpoint.fullname
    end

    it 'labels the engine from the SearchEngine catalog' do
      endpoint = SearchEndpoint.new endpoint_url: 'http://something', search_engine: 'es'
      assert_equal 'Elasticsearch http://something', endpoint.fullname
    end
  end

  describe 'requests_per_minute' do
    let(:endpoint) { search_endpoints(:for_case_queries_case) }

    it 'accepts zero and ordinary positive values' do
      [ 0, 60, 100_000 ].each do |value|
        endpoint.requests_per_minute = value
        assert_predicate endpoint, :valid?, "#{value} should be valid"
      end
    end

    it 'rejects negative, fractional, and out-of-range values instead of storing or crashing on them' do
      [ -5, 1.5, 100_001, 99_999_999_999 ].each do |value|
        endpoint.requests_per_minute = value
        assert_not endpoint.valid?, "#{value} should be invalid"
        assert_predicate endpoint.errors[:requests_per_minute], :any?
      end
    end
  end

  describe 'engines that are turned off' do
    before { AppSetting.current.update!(solr_enabled: false, vespa_enabled: false) }

    it 'cannot be chosen for a new endpoint' do
      endpoint = SearchEndpoint.new(search_engine: 'solr', api_method: 'GET', endpoint_url: 'http://solr.example/select')
      assert_not endpoint.valid?
      assert_includes endpoint.errors[:base], SearchEngine::TURNED_OFF_MESSAGE
    end

    it 'cannot be chosen through a mapper-based preset' do
      endpoint = SearchEndpoint.new(search_engine: 'searchapi', mapper_based_search_engine_id: 'vespa',
                                    api_method: 'GET', endpoint_url: 'http://vespa.example/search/')
      assert_not endpoint.valid?
      assert_includes endpoint.errors[:base], SearchEngine::TURNED_OFF_MESSAGE
    end

    it 'cannot be switched to' do
      endpoint = search_endpoints(:es_try)
      endpoint.search_engine = 'solr'
      assert_not endpoint.valid?
      assert_includes endpoint.errors[:base], SearchEngine::TURNED_OFF_MESSAGE
    end

    it 'still lets existing endpoints on it be edited' do
      endpoint = search_endpoints(:one)
      assert_equal 'solr', endpoint.search_engine
      assert endpoint.update(name: 'Renamed while off')
    end
  end

  describe 'proxy' do
    let(:jsonp_endpoint) { search_endpoints(:for_shared_team_case) }
    it 'prevents JSONP being used' do
      assert_not jsonp_endpoint.update(proxy_requests: true)
    end
  end

  describe 'options' do
    let(:search_endpoint) { search_endpoints(:for_case_queries_case) }

    it 'handles options from fixture file' do
      assert_equal({ 'corpusId'=> 12_345 }, search_endpoint.options)
    end
  end

  # Helper method for CustomHeadersValidatable shared examples
  def create_record_with_custom_headers custom_headers
    SearchEndpoint.new(
      name:           'Test Endpoint',
      endpoint_url:   'http://test.example.com',
      search_engine:  'solr',
      api_method:     'GET',
      custom_headers: custom_headers
    )
  end

  # Helper method for JsonOptionsValidatable shared examples
  def create_record_with_options options
    SearchEndpoint.new(
      name:          'Test',
      endpoint_url:  'http://test.com',
      search_engine: 'solr',
      api_method:    'GET',
      options:       options
    )
  end

  # SearchEndpoint-specific tests
  describe 'basic_auth_credential format validation' do
    it 'accepts username:password format' do
      endpoint = SearchEndpoint.new(
        name: 'Test', endpoint_url: 'http://test.com', search_engine: 'solr',
        api_method: 'GET', basic_auth_credential: 'user:pass', proxy_requests: true
      )
      assert_predicate endpoint, :valid?
    end

    it 'rejects value without colon' do
      endpoint = SearchEndpoint.new(
        name: 'Test', endpoint_url: 'http://test.com', search_engine: 'solr',
        api_method: 'GET', basic_auth_credential: 'no-colon-here', proxy_requests: true
      )
      assert_not endpoint.valid?
      assert_includes endpoint.errors[:basic_auth_credential], 'must be in username:password format'
    end

    it 'allows blank credential' do
      endpoint = SearchEndpoint.new(
        name: 'Test', endpoint_url: 'http://test.com', search_engine: 'solr',
        api_method: 'GET', basic_auth_credential: ''
      )
      assert_predicate endpoint, :valid?
    end
  end

  describe 'basic_auth_credential encryption' do
    it 'round-trips through save and reload' do
      endpoint = SearchEndpoint.create!(
        name:                  'Auth Endpoint',
        endpoint_url:          'http://test.example.com',
        search_engine:         'solr',
        api_method:            'GET',
        basic_auth_credential: 'user:pass',
        proxy_requests:        true
      )
      endpoint.reload
      assert_equal 'user:pass', endpoint.basic_auth_credential
    end
  end

  describe 'masked_basic_auth_credential' do
    it 'always masks password' do
      endpoint = SearchEndpoint.new(basic_auth_credential: 'bob:password')
      assert_equal 'bob:******', endpoint.masked_basic_auth_credential
    end

    it 'returns nil for blank credential' do
      endpoint = SearchEndpoint.new(basic_auth_credential: nil)
      assert_nil endpoint.masked_basic_auth_credential
    end
  end

  describe 'api_basic_auth_credential' do
    it 'always returns nil when require_proxy_with_basic_auth_credentials is true' do
      original = Rails.application.config.require_proxy_with_basic_auth_credentials
      Rails.application.config.require_proxy_with_basic_auth_credentials = true
      endpoint = SearchEndpoint.new(basic_auth_credential: 'bob:password')
      assert_nil endpoint.api_basic_auth_credential
    ensure
      Rails.application.config.require_proxy_with_basic_auth_credentials = original
    end

    it 'returns none nil for blank credential' do
      original = Rails.application.config.require_proxy_with_basic_auth_credentials
      Rails.application.config.require_proxy_with_basic_auth_credentials = false
      endpoint = SearchEndpoint.new(basic_auth_credential: 'bob:password')
      assert_equal 'bob:password', endpoint.api_basic_auth_credential
    ensure
      Rails.application.config.require_proxy_with_basic_auth_credentials = original
    end
  end

  describe 'find_or_initialize_for_user' do
    let(:joey) { users(:joey) }

    it 'matches an existing endpoint even when basic_auth_credential differs' do
      # basic_auth_credential is encrypted non-deterministically, so it must be excluded
      # from the lookup. Passing a *different* credential value here proves the lookup
      # ignores it — otherwise we'd silently create a duplicate row on every wizard run.
      existing = search_endpoints(:one)
      existing.update!(
        search_engine:         'os',
        endpoint_url:          'https://example.com/tmdb/_search',
        api_method:            'POST',
        basic_auth_credential: 'reader:reader',
        proxy_requests:        true,
        owner:                 joey
      )

      found = SearchEndpoint.find_or_initialize_for_user(
        joey,
        search_engine:         'os',
        endpoint_url:          'https://example.com/tmdb/_search',
        api_method:            'POST',
        basic_auth_credential: 'other:creds',
        proxy_requests:        true
      )

      assert_equal existing, found
      assert_predicate found, :persisted?
    end

    # The lookup fields do not identify an endpoint uniquely, so more than one
    # row can match. Which one a database returns without an ORDER BY is not
    # defined and does differ between adapters, so the oldest is chosen.
    it 'returns the oldest match when several endpoints share the lookup fields' do
      shared = {
        search_engine:  'solr',
        endpoint_url:   'https://duplicated.example.com/solr/select',
        api_method:     'GET',
        proxy_requests: false,
      }

      older = SearchEndpoint.create!(shared.merge(owner: joey, options: { 'corpusId' => 1 }))
      newer = SearchEndpoint.create!(shared.merge(owner: joey, options: nil))

      assert_operator older.id, :<, newer.id, 'created ids should be ordered for this to mean anything'

      found = SearchEndpoint.find_or_initialize_for_user(joey, **shared)

      assert_equal older, found
      assert_equal({ 'corpusId' => 1 }, found.options)
    end

    it 'builds a new endpoint when no match exists' do
      endpoint = SearchEndpoint.find_or_initialize_for_user(
        joey,
        search_engine:  'os',
        endpoint_url:   'https://new.example.com/tmdb/_search',
        api_method:     'POST',
        proxy_requests: true
      )

      assert_not endpoint.persisted?
      assert_equal joey, endpoint.owner
    end
  end

  describe 'proxy required with basic auth credentials' do
    it 'requires proxy_requests when require_proxy_with_basic_auth_credentials is true' do
      original = Rails.application.config.require_proxy_with_basic_auth_credentials
      Rails.application.config.require_proxy_with_basic_auth_credentials = true
      endpoint = SearchEndpoint.new(
        name:                  'Test',
        endpoint_url:          'http://test.example.com',
        search_engine:         'solr',
        api_method:            'GET',
        basic_auth_credential: 'bob:password',
        proxy_requests:        false
      )
      assert_not endpoint.valid?
      assert_includes endpoint.errors[:proxy_requests], 'must be enabled when basic auth credentials are present'
    ensure
      Rails.application.config.require_proxy_with_basic_auth_credentials = original
    end

    it 'allows non-proxy when require_proxy_with_basic_auth_credentials is false' do
      original = Rails.application.config.require_proxy_with_basic_auth_credentials
      Rails.application.config.require_proxy_with_basic_auth_credentials = false
      endpoint = SearchEndpoint.new(
        name:                  'Test',
        endpoint_url:          'http://test.example.com',
        search_engine:         'solr',
        api_method:            'GET',
        basic_auth_credential: 'bob:password',
        proxy_requests:        false
      )
      assert_predicate endpoint, :valid?
    ensure
      Rails.application.config.require_proxy_with_basic_auth_credentials = original
    end
  end

  describe 'proxy required for all search endpoints' do
    it 'requires proxy_requests even without basic auth credentials when enabled' do
      with_require_proxy_for_all_search_endpoints(true) do
        endpoint = SearchEndpoint.new(
          name:           'Test',
          endpoint_url:   'http://test.example.com',
          search_engine:  'solr',
          api_method:     'GET',
          proxy_requests: false
        )
        assert_not endpoint.valid?
        assert_includes endpoint.errors[:proxy_requests],
                        'must be enabled: this Quepid instance requires all search requests to be proxied'
      end
    end

    it 'allows non-proxy when disabled' do
      with_require_proxy_for_all_search_endpoints(false) do
        endpoint = SearchEndpoint.new(
          name:           'Test',
          endpoint_url:   'http://test.example.com',
          search_engine:  'solr',
          api_method:     'GET',
          proxy_requests: false
        )
        assert_predicate endpoint, :valid?
      end
    end
  end

  describe 'custom_headers persistence' do
    it 'normalizes after saving and reloading' do
      endpoint = SearchEndpoint.create!(
        name:           'Test Endpoint',
        endpoint_url:   'http://test.example.com',
        search_engine:  'solr',
        api_method:     'GET',
        custom_headers: { 'X-Retry' => 3, 'X-Debug' => true }
      )
      endpoint.reload
      assert_equal '3', endpoint.custom_headers['X-Retry']
      assert_equal 'true', endpoint.custom_headers['X-Debug']
    end
  end
end
