# frozen_string_literal: true

# Book-side verdicts; user_id may be an AI judge. Not the case's ratings (list_ratings).
class ListJudgementsTool < ApplicationMCPTool
  description "Raters' judgements of a book's query/document pairs, by id. rating is on the book's scale, " \
              'null when skipped. Page with after_id: the last id of the previous page.'
  read_only
  property :book_id, type: 'integer', required: true
  property :query_doc_pair_id, type: 'integer', description: 'only the judgements of this pair'
  keyset_paged

  def perform
    judgements = keyset_page(Judgement.joins(:query_doc_pair).where(query_doc_pairs: { book_id: find_book(book_id).id }))
    judgements = judgements.where(query_doc_pair_id: query_doc_pair_id) if query_doc_pair_id
    respond(judgements.map do |j|
      j.as_json(only: [ :id, :query_doc_pair_id, :user_id, :rating, :unrateable, :judge_later, :explanation,
                        :created_at, :updated_at ])
    end)
  end
end
