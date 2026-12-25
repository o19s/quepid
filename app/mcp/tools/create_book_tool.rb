# frozen_string_literal: true

class CreateBookTool < ApplicationMCPTool
  description 'Create a book owned by you, with the rating scale of a scorer'
  property :name, type: 'string', required: true
  property :scorer_id, type: 'integer', required: true, description: 'scorer whose scale the book is judged on'
  property :team_id, type: 'integer', description: 'share the book with this team'
  property :support_implicit_judgements, type: 'boolean'
  property :show_rank, type: 'boolean'

  def perform
    scorer = find_scorer(scorer_id)
    book = current_user.books.build({ name: name, scale: scorer.scale, scale_with_labels: scorer.scale_with_labels,
                                      support_implicit_judgements: support_implicit_judgements,
                                      show_rank: show_rank }.compact)
    book.teams << find_team(team_id) if team_id
    book.save!
    respond book_json(book)
  end
end
