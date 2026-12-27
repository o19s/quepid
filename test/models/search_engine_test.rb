# frozen_string_literal: true

require 'test_helper'

class SearchEngineTest < ActiveSupport::TestCase
  it 'labels known engine ids and falls back to the id' do
    assert_equal 'Elasticsearch', SearchEngine.label('es')
    assert_equal 'Static File', SearchEngine.label(:static)
    assert_equal 'vespa', SearchEngine.label('vespa')
  end

  it 'builds [label, id] select options for every engine' do
    assert_equal SearchEngine::LABELS.keys, SearchEngine.select_options.map(&:last)
    assert_includes SearchEngine.select_options, [ 'Search API', 'searchapi' ]
  end

  it 'offers the engines that are on, plus the one an endpoint already uses' do
    AppSetting.current.update!(solr_enabled: false, algolia_enabled: false)

    assert_equal %w[es os vectara static searchapi], SearchEngine.enabled_options(nil).map(&:last)
    assert_equal %w[solr es os vectara static searchapi], SearchEngine.enabled_options('solr').map(&:last)
  end
end
