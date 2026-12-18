# frozen_string_literal: true

# What a search returned, in rank order. Not "fields" or "explain": they are large, and agents
# here orchestrate Quepid rather than judge documents themselves.
class GetSnapshotDocsTool < ApplicationMCPTool
  description "The documents a snapshot's searches returned in the top k, with the case's current rating " \
              '(null = unrated, and ratings added after the run count). Exactly limit rows back may mean more: narrow with query_ids.'
  read_only
  property :snapshot_id, type: 'integer', required: true
  property :k, type: 'integer', default: 10, description: 'depth: documents at position 1..k'
  collection :query_ids, type: 'integer', description: 'only these queries; default: all'
  property :unrated_only, type: 'boolean', default: false
  property :limit, type: 'integer', description: "rows, default #{DEFAULT_LIMIT}, at most #{MAX_LIMIT}"

  def perform
    # rated_only rows are rated documents Quepid adds for scorers; the search did not return them.
    docs = SnapshotDoc.joins(:snapshot_query)
      .where(snapshot_queries: { snapshot_id: find_snapshot(snapshot_id).id }, rated_only: false)
      .where(position: ..k)
      .select('snapshot_docs.*, snapshot_queries.query_id')
      .order('snapshot_queries.query_id', :position)
    docs = docs.where(snapshot_queries: { query_id: query_ids }) if query_ids.present?
    ratings = Rating.where(query_id: docs.map(&:query_id).uniq).pluck(:query_id, :doc_id, :rating)
      .to_h { |q, d, r| [ [ q, d ], r ] }
    rows = docs.map { |d| { query_id: d.query_id, doc_id: d.doc_id, position: d.position, rating: ratings[[ d.query_id, d.doc_id ]] } }
    rows = rows.select { |row| row[:rating].nil? } if unrated_only
    respond rows.first(capped_limit)
  end
end
