# frozen_string_literal: true

class BookJudgingStatusTool < ApplicationMCPTool
  description "Whether a book is being populated or judged, and each AI judge's progress"
  read_only
  property :book_id, type: 'integer', required: true

  def perform
    book = find_book(book_id)
    judges = (book.ai_judges.to_a + book.on_call_ai_judges).uniq
    judged = book.judgements.where(user_id: judges.map(&:id)).group(:user_id).count
    running = RunJudgeJudyJob.actively_judging_user_ids(book).to_set
    on_call = AiJudge.where(escalates_to_id: judges.map(&:id)).distinct.pluck(:escalates_to_id).to_set
    respond book_id: book.id, pairs: book.query_doc_pairs_within_rank_depth.count,
            populating: PopulateBookJob.populating?(book),
            ai_judges: judges.map { |judge|
              { ai_judge_id: judge.id, name: judge.name, on_call: on_call.include?(judge.id),
                running: running.include?(judge.id), judged: judged.fetch(judge.id, 0),
                problem: judge.judging_problem(book.scale) }
            }
  end
end
