# frozen_string_literal: true

# Book-side verdicts; user_id may be an AI judge. Not the case's ratings (list_ratings).
class ListJudgementsTool < ApplicationMCPTool
  description "Raters' judgements of a book's query/document pairs, by id. rating is on the book's scale, " \
              'null when skipped. Page with after_id: the last id of the previous page.'
  read_only
  property :book_id, type: 'integer', required: true
  property :query_doc_pair_id, type: 'integer', description: 'only the judgements of this pair'
  property :after_id, type: 'integer', default: 0
  property :limit, type: 'integer', description: "default #{DEFAULT_LIMIT}, at most #{MAX_LIMIT}"

  def perform
    judgements = Judgement.joins(:query_doc_pair).where(query_doc_pairs: { book_id: find_book(book_id).id })
      .where(id: (after_id + 1)..).order(:id).limit(capped_limit)
    judgements = judgements.where(query_doc_pair_id: query_doc_pair_id) if query_doc_pair_id
    respond(judgements.map do |j|
      j.as_json(only: [ :id, :query_doc_pair_id, :user_id, :rating, :unrateable, :judge_later, :explanation,
                        :created_at, :updated_at ])
    end)
  end
end
