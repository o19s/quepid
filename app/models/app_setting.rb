# frozen_string_literal: true

# == Schema Information
#
# Table name: app_settings
#
#  id                 :bigint           not null, primary key
#  algolia_enabled    :boolean          default(TRUE), not null
#  es_enabled         :boolean          default(TRUE), not null
#  os_enabled         :boolean          default(TRUE), not null
#  postgresql_enabled :boolean          default(FALSE), not null
#  qdrant_enabled     :boolean          default(TRUE), not null
#  searchapi_enabled  :boolean          default(TRUE), not null
#  solr_enabled       :boolean          default(TRUE), not null
#  static_enabled     :boolean          default(TRUE), not null
#  vectara_enabled    :boolean          default(TRUE), not null
#  vespa_enabled      :boolean          default(TRUE), not null
#  created_at         :datetime         not null
#  updated_at         :datetime         not null
#
# Instance-wide settings administrators change from the admin area, kept in a single row.
class AppSetting < ApplicationRecord
  # Not memoized: other web and job processes must see a change without a restart.
  def self.current
    first_or_initialize
  end

  # Every engine an administrator can turn on or off, id => name. Each has an <id>_enabled column.
  def self.search_engines
    SearchEngine::LABELS.merge(MapperBasedSearchEngine.all.to_h { |engine| [ engine.id, engine.name ] },
                               'postgresql' => 'PostgreSQL search')
  end

  # An engine without a column (e.g. a legacy id on an old endpoint) can't be turned off.
  def search_engine_enabled? id
    false != self["#{id}_enabled"]
  end
end
