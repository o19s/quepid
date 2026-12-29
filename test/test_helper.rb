# frozen_string_literal: true

# Mutant (config/mutant.yml) loads this helper too; skip coverage there so it doesn't overwrite coverage/.
unless defined?(Mutant)
  require 'simplecov'
  SimpleCov.start do
    enable_coverage :branch
  end
end

ENV['RAILS_ENV'] ||= 'test'
require_relative '../config/environment'
require 'rails/test_help'
require 'minitest/reporters'
require 'minitest/spec'
require 'webmock/minitest'
require 'mutant/minitest/coverage'
WebMock.disable_net_connect!(allow_localhost: true)

Dir[Rails.root.join('test/support/**/*.rb')]
  .each { |f| require f }

Minitest::Reporters.use! [ Minitest::Reporters::ProgressReporter.new, Minitest::Reporters::JUnitReporter.new ]

# A real request or job starts with a fresh Current (Rails resets it), but an integration test's
# own thread keeps whatever it cached between requests. Reset around each request so a value the
# test read before a request (e.g. AppSetting.current) isn't stale after it.
module ResetCurrentAroundIntegrationRequests
  def process(...)
    Current.reset
    super
  ensure
    Current.reset
  end
end
ActionDispatch::Integration::Session.prepend(ResetCurrentAroundIntegrationRequests)

module ActiveSupport
  class TestCase
    # TODO: Remove when Devise fixes https://github.com/heartcombo/devise/issues/5705
    ActiveSupport.on_load(:action_mailer) do
      Rails.application.reload_routes_unless_loaded
    end

    include ActiveJob::TestHelper

    # Run tests in parallel with specified workers
    # parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    extend Minitest::Spec::DSL

    # Add more helper methods to be used by all tests here...
    def login_user user = nil
      user ||= @user
      @controller.send(:auto_login, user)
    end

    # in Minitest 6, it will fail to do an assert_equal on a nil, so weird workaround
    # to shut up deprecation warnings.
    def assert_nil_or_equal source, target
      if source.blank?
        assert_nil target
      else
        assert_equal source, target
      end
    end

    def with_require_proxy_with_basic_auth value
      original = Rails.application.config.require_proxy_with_basic_auth_credentials
      Rails.application.config.require_proxy_with_basic_auth_credentials = value
      yield
    ensure
      Rails.application.config.require_proxy_with_basic_auth_credentials = original
    end

    def with_require_proxy_for_all_search_endpoints value
      original = Rails.application.config.require_proxy_for_all_search_endpoints
      Rails.application.config.require_proxy_for_all_search_endpoints = value
      yield
    ensure
      Rails.application.config.require_proxy_for_all_search_endpoints = original
    end

    def with_proxy_allowlist_admin_managed value
      original = Rails.application.config.proxy_allowlist_admin_managed
      Rails.application.config.proxy_allowlist_admin_managed = value
      yield
    ensure
      Rails.application.config.proxy_allowlist_admin_managed = original
    end

    def with_postgres_search_enabled value
      setting = AppSetting.current
      original = setting.postgresql_enabled
      setting.update!(postgresql_enabled: value)
      yield
    ensure
      setting.update!(postgresql_enabled: original)
    end

    # A job row as Solid Queue keeps it while queued (the test adapter writes none), for checks that
    # ask Solid Queue whether a book job is in flight. Records become GlobalID arguments.
    def queued_solid_queue_job job_class, *args
      arguments = args.map { |arg| arg.respond_to?(:to_global_id) ? { '_aj_globalid' => arg.to_global_id.to_s } : arg }
      SolidQueue::Job.create!(class_name: job_class.name, queue_name: job_class.queue_name,
                              arguments: { 'arguments' => arguments })
    end

    def with_cookies_url value
      original = Rails.application.config.cookies_url
      Rails.application.config.cookies_url = value
      yield
    ensure
      Rails.application.config.cookies_url = original
    end

    def login_user_for_integration_test user
      # We don't actually want to load up scores...
      Bullet.enable = false
      # post the login and follow through to the home page
      post '/users/login', params: { user: { email: user.email, password: 'password' } }

      # avoid the follow redirect so we dont' invoke the home_controller.'
      # follow_redirect!
      # assert_equal 200, status
      # assert_equal '/', path

      Bullet.enable = true
    end
  end
end
