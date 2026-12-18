# frozen_string_literal: true

class CreateCaseTool < ApplicationMCPTool
  description 'Create a case (with its first try) owned by you'
  property :case_name, type: 'string', required: true
  property :scorer_id, type: 'integer', description: 'scorer to grade with; default: your default scorer'
  property :book_id, type: 'integer', description: 'book the case draws judgements from'

  def perform
    kase = current_user.cases.build(case_name: case_name)
    kase.scorer = find_scorer(scorer_id) if scorer_id
    kase.book = find_book(book_id) if book_id
    kase.save!
    track { Analytics::Tracker.track_case_created_event current_user, kase, 1 == current_user.cases.count }
    respond case_json(kase)
  end
end
