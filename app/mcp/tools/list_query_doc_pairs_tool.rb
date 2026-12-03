# frozen_string_literal: true

# The book side: the unit a human or AI judge rates. Not the case's queries and ratings.
class ListQueryDocPairsTool < ApplicationMCPTool
  description 'The query/document pairs of a book, by id. Page with after_id: the last id of the previous page.'
  read_only
  property :book_id, type: 'integer', required: true
  property :query_text, type: 'string', description: 'only the pairs of this query'
  property :include_document_fields, type: 'boolean', default: false,
                                     description: 'add document_fields, a JSON text often several KB per pair'
  property :after_id, type: 'integer', default: 0
  property :limit, type: 'integer', description: "default #{DEFAULT_LIMIT}, at most #{MAX_LIMIT}"

  def perform
    pairs = find_book(book_id).query_doc_pairs.where(id: (after_id + 1)..).order(:id).limit(capped_limit)
    pairs = pairs.where(query_text: query_text) if query_text
    fields = [ :id, :query_text, :doc_id, :position, :information_need, :notes, :created_at, :updated_at ]
    fields << :document_fields if include_document_fields
    respond(pairs.map { |pair| pair.as_json(only: fields) })
  end
end
