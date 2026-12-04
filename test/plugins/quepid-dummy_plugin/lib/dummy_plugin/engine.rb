# frozen_string_literal: true

module DummyPlugin
  # A plugin with pages: one page listing the signed-in user's cases.
  class Engine < ::Rails::Engine
    isolate_namespace DummyPlugin

    initializer 'dummy_plugin.register' do
      Quepid::Plugins.register(name: 'dummy', types: [ :page, :search_engine ], label: 'Dummy Plugin', icon: 'bi-puzzle',
                               vendor: 'Quepid tests', repository: 'https://github.com/o19s/quepid',
                               description: 'Test plugin with a page.', engine: self, quepid_api: 1,
                               search_engines: [ {
                                 id: 'dummy_engine', name: 'Dummy Engine', logo: 'dummy_engine',
                                 api_method: 'GET', search_url: 'https://search.example.com/search',
                                 query_params: 'q=#$query##', id_field: 'id', title_field: 'title',
                                 test_query: 'q=test', mapper_file: 'mappers/dummy_engine.js'
                               } ])
      # An endpoint-only plugin: no label, no sidebar item.
      Quepid::Plugins.register(name: 'dummy_api', types: [ :headless ], description: 'Test plugin without pages.',
                               engine: DummyPlugin::Api, quepid_api: 1)
    end
  end
end
