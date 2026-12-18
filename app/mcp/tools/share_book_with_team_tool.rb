# frozen_string_literal: true

class ShareBookWithTeamTool < ApplicationMCPTool
  description 'Share a book with one of your teams'
  property :book_id, type: 'integer', required: true
  property :team_id, type: 'integer', required: true

  def perform
    book = find_book(book_id)
    team = find_team(team_id)
    team.books << book unless team.books.exists?(book.id)
    respond book_id: book.id, team_id: team.id, shared: true
  end
end
