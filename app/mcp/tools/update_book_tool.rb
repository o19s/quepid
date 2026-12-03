# frozen_string_literal: true

class UpdateBookTool < ApplicationMCPTool
  description "Change a book's name, guidelines or flags"
  property :book_id, type: 'integer', required: true
  property :name, type: 'string'
  property :scoring_guidelines, type: 'string'
  property :support_implicit_judgements, type: 'boolean'
  property :show_rank, type: 'boolean'
  property :archived, type: 'boolean'

  def perform
    book = find_book(book_id)
    book.update!({ name: name, scoring_guidelines: scoring_guidelines,
                   support_implicit_judgements: support_implicit_judgements,
                   show_rank: show_rank, archived: archived }.compact)
    respond book_json(book)
  end
end
