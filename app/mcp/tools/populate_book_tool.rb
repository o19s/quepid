# frozen_string_literal: true

# The server-side twin of the case page's book sync (utils/book_sync.js): sends the documents
# a snapshot returned to the book as query/doc pairs, for its judges to rate.
class PopulateBookTool < ApplicationMCPTool
  description "Send the top k documents of a case's snapshot to a book as query/doc pairs, in the background, " \
              "for the book's judges. AI judges set to auto-run start on new pairs by themselves."
  property :case_id, type: 'integer', required: true
  property :snapshot_id, type: 'integer', description: "default: the case's newest snapshot"
  property :book_id, type: 'integer', description: "default: the case's book"
  property :k, type: 'integer', default: 10, description: 'depth: documents at position 1..k'

  def perform
    kase = find_case(case_id)
    book = book_id ? find_book(book_id) : kase.book
    raise Error, "Case #{kase.id} has no book; pass book_id" unless book
    raise Error, "Book #{book.id} is already being populated; try again when it finishes" if PopulateBookJob.populating?(book)

    snapshot = snapshot_id ? find_snapshot(snapshot_id) : kase.snapshots.order(:id).last
    raise Error, "Snapshot #{snapshot_id} is not in case #{kase.id}" if snapshot.nil? || snapshot.case_id != kase.id

    pairs = query_doc_pairs(snapshot)
    raise Error, "Snapshot #{snapshot.id} has no documents in the top #{k}" if pairs.empty?

    blob = DeferredPayload.stash!({ query_doc_pairs: pairs }.with_indifferent_access,
                                  filename: "book_populate_#{book.id}.bin.zip")
    Analytics::Tracker.track_query_doc_pairs_bulk_updated_event current_user, book, book.query_doc_pairs.empty?
    PopulateBookJob.perform_later book, kase, blob
    respond book_id: book.id, case_id: kase.id, snapshot_id: snapshot.id, pairs: pairs.size, queued: true,
            poll: "book_judging_status with book_id #{book.id}: done when populating is false"
  end

  private

  def query_doc_pairs snapshot
    names = display_fields(snapshot.try&.field_spec)
    SnapshotDoc.joins(snapshot_query: :query)
      .where(snapshot_queries: { snapshot_id: snapshot.id }, rated_only: false, position: ..k)
      .select('snapshot_docs.doc_id', 'snapshot_docs.position', 'snapshot_docs.fields', 'queries.query_text')
      .map do |doc|
        source = doc.fields.present? ? JSON.parse(doc.fields) : {}
        fields = names.empty? ? source : names.to_h { |key, name| [ key, source[name] ] }.compact
        { query_text: doc.query_text, doc_id: doc.doc_id, position: doc.position, document_fields: fields }
      end
  end

  # field_spec entries are "name" or "type:name" (e.g. "id:_id, title:name, thumb:img, brand").
  # Like book_sync.js, a pair keeps the try's displayed fields, keyed title/thumb/image or by name.
  # shortcut: nested names ("a.b") and functions are looked up flat, upgrade if a book needs them.
  def display_fields field_spec
    field_spec.to_s.split(/[\s,]+/).filter_map do |entry|
      type, name = entry.include?(':') ? entry.split(':', 2) : [ nil, entry ]
      next if 'id' == type || '_id' == name

      [ %w[title thumb image].include?(type) ? type : name, name ]
    end
  end
end
