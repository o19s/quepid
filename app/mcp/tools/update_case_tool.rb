# frozen_string_literal: true

class UpdateCaseTool < ApplicationMCPTool
  description 'Rename a case, or change its scorer, book or nightly flag'
  property :case_id, type: 'integer', required: true
  property :case_name, type: 'string'
  property :scorer_id, type: 'integer'
  property :book_id, type: 'integer', description: '0 detaches the book'
  property :nightly, type: 'boolean'

  def perform
    kase = find_case(case_id)
    kase.case_name = case_name unless case_name.nil?
    kase.scorer = find_scorer(scorer_id) unless scorer_id.nil?
    kase.book = book_id.zero? ? nil : find_book(book_id) unless book_id.nil?
    kase.nightly = nightly unless nightly.nil?
    kase.save!
    track { Analytics::Tracker.track_case_updated_event current_user, kase }
    respond case_json(kase)
  end
end
