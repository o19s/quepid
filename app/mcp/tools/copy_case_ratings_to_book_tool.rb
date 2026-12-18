# frozen_string_literal: true

# Ratings made in a case become book judgements only while the case has a book
# (JudgementFromRatingJob). This catches up the ratings made or imported before that,
# as judgements by the API key's owner, so the book's merge sees them as human.
class CopyCaseRatingsToBookTool < ApplicationMCPTool
  BATCH = 1000

  description "Copy a case's ratings into its book as your judgements, in the background, for ratings made " \
              'or imported before the case had a book. Existing judgements of yours are updated, not duplicated.'
  property :case_id, type: 'integer', required: true
  property :unchanged_since, type:        'string',
                             description: 'ISO time: only ratings not changed after it (e.g. the import time), ' \
                                          'skipping ones a judge sync has since rewritten'
  property :dry_run, type: 'boolean', default: false, description: 'only count what would be copied'

  def perform
    kase = find_case(case_id)
    raise Error, "Case #{kase.id} has no book" unless kase.book

    ratings = Rating.joins(:query).where(queries: { case_id: kase.id })
    total = ratings.count
    ratings = ratings.where(updated_at: ..cutoff) if unchanged_since
    ids = ratings.pluck(:id)
    ids.each_slice(BATCH) { |slice| JudgementFromRatingJob.perform_later(current_user, slice) } unless dry_run
    respond case_id: kase.id, book_id: kase.book.id, ratings: total, copying: ids.size,
            skipped: total - ids.size, queued: !dry_run && ids.any?, judge_user_id: current_user.id
  end

  private

  def cutoff
    Time.zone.parse(unchanged_since) or raise Error, "unchanged_since #{unchanged_since.inspect} is not a time"
  rescue ArgumentError
    raise Error, "unchanged_since #{unchanged_since.inspect} is not a time"
  end
end
