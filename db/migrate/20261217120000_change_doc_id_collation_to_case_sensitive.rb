# frozen_string_literal: true

# Document ids come from the search engine's unique key, which Solr, Elasticsearch
# and OpenSearch all compare exactly, so "ABC" and "abc" can be two different
# documents. On MySQL the doc_id columns inherited case-insensitive table defaults
# (latin1_swedish_ci, utf8mb3_unicode_ci), so lookups such as
# `query.ratings.where(doc_id: 'abc')` also matched "ABC". PostgreSQL and SQLite
# already compare doc_id exactly; this brings MySQL in line, as was done for
# query_text in 20250212153702 and 20251024193144.
class ChangeDocIdCollationToCaseSensitive < ActiveRecord::Migration[8.1]
  ORIGINAL_ENCODINGS = {
    ratings:         'CHARACTER SET latin1 COLLATE latin1_swedish_ci',
    snapshot_docs:   'CHARACTER SET latin1 COLLATE latin1_swedish_ci',
    query_doc_pairs: 'CHARACTER SET utf8mb3 COLLATE utf8mb3_unicode_ci',
  }.freeze

  def up
    # ALTER TABLE ... MODIFY ... COLLATE is MySQL-only DDL. PostgreSQL and SQLite
    # already compare doc_id case-sensitively, so there's nothing to change there.
    return unless 'Mysql2' == connection.adapter_name

    ORIGINAL_ENCODINGS.each_key do |table|
      execute "ALTER TABLE #{table} MODIFY doc_id VARCHAR(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin"
    end
  end

  def down
    return unless 'Mysql2' == connection.adapter_name

    # Going back to latin1 fails if a doc_id now holds characters latin1 can't store.
    ORIGINAL_ENCODINGS.each do |table, encoding|
      execute "ALTER TABLE #{table} MODIFY doc_id VARCHAR(500) #{encoding}"
    end
  end
end
