# frozen_string_literal: true

require 'test_helper'

module Quepid
  class PluginsTest < ActiveSupport::TestCase
    cover 'Quepid::Plugins*'

    # An engine-like object: Rack app with a root directory.
    FakeEngine = Struct.new(:root) do
      def call _env = nil
        [ 200, {}, [] ]
      end
    end

    setup do
      @saved = Quepid::Plugins.installed.index_by(&:name)
      Quepid::Plugins.reset!
      @engine = FakeEngine.new(Pathname.new(Dir.mktmpdir))
    end

    teardown do
      Quepid::Plugins.reset!(@saved)
      FileUtils.rm_rf(@engine.root)
    end

    # A headless plugin unless the test says otherwise.
    def register **options
      types = options.delete(:types) || [ (:page if options[:label]), (:search_engine if options[:search_engines].present?) ].compact.presence || [ :headless ]
      Quepid::Plugins.register(name: 'sample', types:, engine: @engine, quepid_api: Quepid::Plugins::API_VERSION, **options)
    end

    test 'registers a plugin with pages' do
      plugin = register(label: 'Sample', icon: 'bi-star', description: 'A sample.')

      assert_equal [ plugin ], Quepid::Plugins.installed
      assert_equal plugin, Quepid::Plugins.find('sample')
      assert_predicate plugin, :pages?
      assert_equal 'plugins/sample', plugin.path
      assert_nil plugin.gem_name
    end

    test 'registers an endpoint-only plugin without label and icon' do
      assert_not_predicate register, :pages?
    end

    test 'refuses another plugin API version' do
      error = assert_raises(Quepid::Plugins::Error) do
        Quepid::Plugins.register(name: 'sample', types: [ :headless ], engine: @engine, quepid_api: Quepid::Plugins::API_VERSION + 1)
      end
      assert_match(/plugin API/, error.message)
    end

    test 'refuses invalid names' do
      [ 'Sample', 'with-dash', '1st', '', 'a b' ].each do |name|
        assert_raises(Quepid::Plugins::Error, name) do
          Quepid::Plugins.register(name: name, types: [ :headless ], engine: @engine, quepid_api: Quepid::Plugins::API_VERSION)
        end
      end
    end

    test 'refuses a name already registered' do
      register
      assert_raises(Quepid::Plugins::Error) { register }
    end

    test 'refuses a label without an icon and the reverse' do
      assert_raises(Quepid::Plugins::Error) { register(label: 'Sample') }
      assert_raises(Quepid::Plugins::Error) { register(icon: 'bi-star') }
    end

    test 'records the stated types, vendor and repository' do
      plugin = register(types: [ :headless ], vendor: 'Acme', repository: 'https://example.com/acme/sample')

      assert_equal [ :headless ], plugin.types
      assert_equal [ 'Headless' ], plugin.type_labels
      assert_equal 'Acme', plugin.vendor
      assert_equal 'https://example.com/acme/sample', plugin.repository
    end

    test 'refuses missing, unknown, unsupported and mismatched types' do
      assert_raises(Quepid::Plugins::Error) { register(types: []) }
      assert_raises(Quepid::Plugins::Error) { register(types: [ :widget ]) }
      error = assert_raises(Quepid::Plugins::Error) { register(types: [ :scorer ]) }
      assert_match(/does not support yet/, error.message)
      assert_raises(Quepid::Plugins::Error) { register(types: [ :page ]) } # no label
      assert_raises(Quepid::Plugins::Error) { register(types: [ :headless ], label: 'Sample', icon: 'bi-star') }
      assert_raises(Quepid::Plugins::Error) { register(types: [ :search_engine ]) } # no search_engines
    end

    test 'refuses a repository that is not an http(s) URL' do
      assert_raises(Quepid::Plugins::Error) { register(repository: 'javascript:alert(1)') }
    end

    test 'refuses a plugin that ships migrations' do
      FileUtils.mkdir_p(@engine.root.join('db/migrate'))
      error = assert_raises(Quepid::Plugins::Error) { register }
      assert_match(/migrations/, error.message)
    end

    test 'a plugin is enabled until a setting disables it' do
      register(label: 'Sample', icon: 'bi-star')
      assert Quepid::Plugins.enabled?('sample')
      assert_equal [ 'sample' ], Quepid::Plugins.enabled_with_pages.map(&:name)

      PluginSetting.create!(name: 'sample', enabled: false)
      assert_not Quepid::Plugins.enabled?('sample')
      assert_empty Quepid::Plugins.enabled_with_pages
    end

    test 'enabled_with_pages leaves out endpoint-only plugins' do
      register
      assert_empty Quepid::Plugins.enabled_with_pages
    end

    test 'user_for returns the API key owner' do
      user = users(:random)
      key = ApiKey.create!(user: user, token: SecureRandom.hex)

      assert_equal user, Quepid::Plugins.user_for(request_with("Bearer #{key.token_digest}"))
      assert_equal user, Quepid::Plugins.user_for(request_with(%(Token token="#{key.token_digest}")))
    end

    test 'user_for returns nil without a key, for an unknown key and for a locked user' do
      locked_key = ApiKey.create!(user: users(:locked_user), token: SecureRandom.hex)

      assert_nil Quepid::Plugins.user_for(request_with(nil))
      assert_nil Quepid::Plugins.user_for(request_with('Bearer nope'))
      assert_nil Quepid::Plugins.user_for(request_with("Bearer #{locked_key.token_digest}"))
    end

    test 'resolves a search engine mapper file against the plugin root' do
      @engine.root.join('mappers').mkpath
      @engine.root.join('mappers/sample.js').write('docsMapper = function (data) { return []; };')

      plugin = register(search_engines: [ { 'id' => 'sample_engine', 'name' => 'Sample', 'mapper_file' => 'mappers/sample.js' } ])

      definition = plugin.search_engines.first
      assert_equal 'sample_engine', definition[:id]
      assert_equal @engine.root.join('mappers/sample.js').to_s, definition[:mapper_file]
      assert_equal [ definition ], Quepid::Plugins.search_engines
    end

    test 'a disabled plugin contributes no search engines' do
      @engine.root.join('sample.js').write('')
      register(search_engines: [ { id: 'sample_engine', name: 'Sample', mapper_file: 'sample.js' } ])
      PluginSetting.create!(name: 'sample', enabled: false)

      assert_empty Quepid::Plugins.search_engines
    end

    test 'refuses a search engine without its mapper file, with a bad id, or contributed twice' do
      assert_raises(Quepid::Plugins::Error) { register(search_engines: [ { id: 'sample_engine', mapper_file: 'missing.js' } ]) }

      @engine.root.join('sample.js').write('')
      assert_raises(Quepid::Plugins::Error) { register(search_engines: [ { id: 'Bad-Id', mapper_file: 'sample.js' } ]) }

      register(search_engines: [ { id: 'sample_engine', mapper_file: 'sample.js' } ])
      error = assert_raises(Quepid::Plugins::Error) do
        Quepid::Plugins.register(name: 'other', types: [ :search_engine ], engine: @engine, quepid_api: Quepid::Plugins::API_VERSION,
                                 search_engines: [ { id: 'sample_engine', mapper_file: 'sample.js' } ])
      end
      assert_match(/another plugin/, error.message)
    end

    test 'refuses a search engine id listed twice by one plugin, and keeps distinct ones' do
      @engine.root.join('sample.js').write('')
      error = assert_raises(Quepid::Plugins::Error) do
        register(search_engines: [ { id: 'sample_engine', mapper_file: 'sample.js' }, { id: 'sample_engine', mapper_file: 'sample.js' } ])
      end
      assert_match(/lists search engine "sample_engine" twice/, error.message)

      plugin = register(search_engines: [ { id: 'sample_one', mapper_file: 'sample.js' }, { id: 'sample_two', mapper_file: 'sample.js' } ])
      assert_equal %w[sample_one sample_two], plugin.search_engines.pluck(:id)
    end

    test 'check_contributions! refuses a search engine id Quepid already has, and unknown attributes' do
      @engine.root.join('sample.js').write('')
      register(search_engines: [ { id: 'vespa', mapper_file: 'sample.js' } ])
      assert_raises(Quepid::Plugins::Error) { Quepid::Plugins.check_contributions! }

      Quepid::Plugins.reset!
      register(search_engines: [ { id: 'sample_engine', mapper_file: 'sample.js', no_such_attribute: 1 } ])
      assert_raises(ActiveModel::UnknownAttributeError) { Quepid::Plugins.check_contributions! }
    end

    test 'refuses public files outside public/images' do
      @engine.root.join('public').mkpath
      @engine.root.join('public/index.html').write('')

      assert_raises(Quepid::Plugins::Error) { register }
    end

    private

    def request_with authorization
      env = Rack::MockRequest.env_for('/')
      env['HTTP_AUTHORIZATION'] = authorization if authorization
      ActionDispatch::Request.new(env)
    end
  end
end
