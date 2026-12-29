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

    reversible do |dir|
      dir.up do
        # Carry over the POSTGRES_SEARCH_ENABLED env var this replaces, so upgrading doesn't silently turn
        # PostgreSQL search off.
        execute 'INSERT INTO app_settings (postgresql_enabled, created_at, updated_at) VALUES (TRUE, NOW(), NOW())' if ActiveModel::Type::Boolean.new.cast(ENV.fetch('POSTGRES_SEARCH_ENABLED', nil))
      end
    end
  end
end
