# frozen_string_literal: true

# Which documents a query returned in a snapshot, in rank order. Not "fields" or "explain":
# they are large, and agents here orchestrate Quepid rather than judge documents themselves.
class SnapshotDocCollection < QuepidCollection
  model SnapshotDoc
  description 'One document a query returned in a snapshot, with its rank.'
  fields :id, :doc_id, :position, :rated_only, :snapshot_query

  computed :rating, :float,
           sql: 'SELECT ratings.rating FROM ratings JOIN snapshot_queries sq ON sq.query_id = ratings.query_id ' \
                'WHERE sq.id = {table}.snapshot_query_id AND ratings.doc_id = {table}.doc_id LIMIT 1',
           doc: "the case's current rating of this document for this query; null = unrated"

  instructions <<~TXT
    One document returned for one query in a snapshot. "position" is its rank (1 = top).
    "rated_only" rows were not returned by the search; they are rated documents Quepid added
    so scorers see them: leave them out ({"rated_only": false}) when looking at what the search returned.
    "rating" is the current case rating (null = unrated), not the rating at snapshot time.
    Filter by query with {"$lookup": {"from": "snapshot_query", "localField": "snapshot_query",
    "foreignField": "_id", "as": "sq"}} and {"$match": {"sq.snapshot": <snapshot id>}}.
  TXT

  def scope_for user
    SnapshotDoc.joins(snapshot_query: :snapshot).where(snapshots: { case_id: visible_case_ids(user) })
  end
end
