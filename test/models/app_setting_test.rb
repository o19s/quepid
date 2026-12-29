# frozen_string_literal: true

require 'test_helper'

class AppSettingTest < ActiveSupport::TestCase
  test 'current loads the row once per request or job' do
    Current.reset
    queries = 0
    counter = ->(*, payload) { queries += 1 if 'AppSetting Load' == payload[:name] }

    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
      ActiveRecord::Base.uncached do
        5.times { SearchEngine.enabled?('solr') }
      end
    end

    assert_equal 1, queries
  end

  test 'a saved change is seen straight away' do
    assert SearchEngine.enabled?('solr')

    AppSetting.find(AppSetting.current.id).update!(solr_enabled: false)

    assert_not SearchEngine.enabled?('solr')
  end

  test 'a new request or job starts from the database again' do
    AppSetting.current
    AppSetting.where(id: AppSetting.current.id).update_all(solr_enabled: false)
    assert SearchEngine.enabled?('solr')

    Current.reset

    assert_not SearchEngine.enabled?('solr')
  end

  test 'every engine has a column, so it can be switched' do
    engines = SearchEngine::LABELS.keys + MapperBasedSearchEngine.all.map(&:id) + [ 'postgresql' ]

    assert_equal engines.uniq.sort, AppSetting.search_engines.keys.sort
  end
end
