# frozen_string_literal: true

class ListBooksTool < ApplicationMCPTool
  description 'Your books (judgement corpora, owned or shared with your teams)'
  read_only

  def perform
    respond(current_user.books_involved_with.order(:name).map { |book| book_json(book) })
  end
end
