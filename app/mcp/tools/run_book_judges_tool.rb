# frozen_string_literal: true

# Starts a book's AI judges the way the book page's "Run" button does (BooksController#run_judge_judy).
# Quepid rates; the agent only asks it to. Judgements are copied to the cases' ratings as they land.
class RunBookJudgesTool < ApplicationMCPTool
  description "Start a book's AI judges on its unjudged query/doc pairs, in the background. " \
              "Judgements reach the linked cases' ratings as they are made. Spends the judges' LLM calls."
  property :book_id, type: 'integer', required: true
  property :ai_judge_id, type: 'integer', description: 'default: every AI judge assigned to the book'
  property :number_of_pairs, type: 'integer', description: 'at most this many pairs per judge; default: all'

  def perform
    book = find_book(book_id)
    judges = ai_judge_id ? [ book.working_ai_judge(ai_judge_id) || raise(Error, "AI judge #{ai_judge_id} not found in book #{book.id}") ] : book.ai_judges.to_a
    raise Error, "Book #{book.id} has no AI judge" if judges.empty?

    started = []
    skipped = []
    judges.each do |judge|
      reason = skip_reason(book, judge)
      next skipped << { ai_judge_id: judge.id, name: judge.name, reason: reason } if reason

      RunJudgeJudyJob.perform_later(book, judge, number_of_pairs)
      started << { ai_judge_id: judge.id, name: judge.name }
    end
    respond book_id: book.id, started: started, skipped: skipped,
            poll: "book_judging_status with book_id #{book.id}: done when no judge is running"
  end

  private

  def skip_reason book, judge
    return 'on call: it only judges what another judge escalates to it' if judge.on_call?

    problem = judge.judging_problem(book.scale)
    return "can't run: #{problem}" if problem

    'already running' if RunJudgeJudyJob.active_for(book, judge).any?
  end
end
