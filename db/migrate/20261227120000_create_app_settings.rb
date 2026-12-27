# frozen_string_literal: true

class CreateAppSettings < ActiveRecord::Migration[8.1]
  def change
    create_table :app_settings do |t|
      %w[solr es os vectara algolia static searchapi vespa qdrant].each do |engine|
        t.boolean "#{engine}_enabled", null: false, default: true
      end
      t.boolean :postgresql_enabled, null: false, default: false
      t.timestamps
    end
  end
end
