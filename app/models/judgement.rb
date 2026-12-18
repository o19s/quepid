# frozen_string_literal: true

# == Schema Information
#
# Table name: judgements
#
#  id                          :bigint           not null, primary key
#  confidence                  :float(24)
#  explanation                 :text(65535)
#  judge_later                 :boolean          default(FALSE)
#  rating                      :float(24)
#  unrateable                  :boolean          default(FALSE)
#  created_at                  :datetime         not null
#  updated_at                  :datetime         not null
#  escalated_from_judgement_id :bigint
#  query_doc_pair_id           :bigint           not null
#  user_id                     :integer
#
# Indexes
#
#  index_judgements_on_escalated_from_judgement_id    (escalated_from_judgement_id) UNIQUE
#  index_judgements_on_query_doc_pair_id              (query_doc_pair_id)
#  index_judgements_on_user_id_and_query_doc_pair_id  (user_id,query_doc_pair_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (escalated_from_judgement_id => judgements.id) ON DELETE => nullify
#  fk_rails_...  (query_doc_pair_id => query_doc_pairs.id)
#
class Judgement < ApplicationRecord
  after_validation :reset_confidence_tracking
  after_commit :sync_case_ratings
  after_commit :broadcast_judge_activity

  belongs_to :query_doc_pair
  belongs_to :user, optional: true

  # Set when an on-call judge made this judgement because another judge's
  # answer on the same pair was unrateable (docs/todo/escalating_judges.md).
  belongs_to :escalated_from_judgement,
             class_name: 'Judgement',
             optional:   true,
             inverse_of: :escalation
  has_one :escalation,
          class_name:  'Judgement',
          foreign_key: :escalated_from_judgement_id,
          inverse_of:  :escalated_from_judgement,
          dependent:   :nullify

  validates :user_id, :uniqueness => { :scope => :query_doc_pair_id }, unless: -> { user_id.nil? }
  validates :rating,
            presence: true, unless: :rating_not_required?
  # How sure the judge was of this rating, as it reported it (ADR 0008). nil means it reported
  # none, which is not the same as 0 or 1.
  validates :confidence, numericality: { in: 0..1 }, allow_nil: true

  def rating_not_required?
    unrateable || judge_later
  end

  # Who made the judgement, as a book's judgement merge tiers name it (ADR 0007).
  JUDGE_KINDS = %w[human ai anonymous].freeze

  def judge_kind
    if user.nil? then 'anonymous'
    elsif user.ai_judge? then 'ai'
    else 'human'
    end
  end

  scope :rateable, -> { where(unrateable: false).where(judge_later: false) }

  # LlmService starts an unrateable judgement's explanation with this when the call to the model
  # failed, as opposed to the judge declining to rate.
  FAILED_CALL_PREFIX = 'BOOM'

  # RunJudgeJudyJob opens an on-call judge's explanation with a note that starts with this and
  # ends with a blank line.
  ESCALATION_NOTE_PREFIX = 'Escalated from'

  # SQL condition: the explanation is a failed call's, with or without an escalation note before it.
  # The note has no blank line inside it (it squishes the reason it quotes), so a failed call must
  # follow the note's own blank line, not one in a later paragraph.
  def self.failed_call_condition
    explanation = arel_table[:explanation]
    note = "#{ESCALATION_NOTE_PREFIX} %\n\n"
    after_note = explanation.matches("#{note}#{FAILED_CALL_PREFIX}%")
      .and(explanation.does_not_match("#{note}%\n\n#{FAILED_CALL_PREFIX}%"))
    explanation.matches("#{FAILED_CALL_PREFIX}%").or(after_note)
  end

  # `from`'s unrateable judgements in `book` that nobody has escalated yet,
  # skipping pairs `to` has already judged (it can't judge a pair twice).
  # A judge marking a pair "judge later" is a person deferring, not a judge
  # failing, so only unrateable counts.
  scope :awaiting_escalation, ->(book, from:, to:) do
    joins(:query_doc_pair)
      .where(query_doc_pairs: { book_id: book.id })
      .where(user: from, unrateable: true)
      .where.not(id: Judgement.where.not(escalated_from_judgement_id: nil).select(:escalated_from_judgement_id))
      .where.not(query_doc_pair_id: Judgement.where(user: to).select(:query_doc_pair_id))
  end

  def rating= val
    self.unrateable = false unless val.nil?
    self.judge_later = false unless val.nil?
    write_attribute(:rating, val)
  end

  def confidence= val
    @confidence_assigned = true
    super
  end

  # Why an AI judge's answer was unrateable, as a phrase ("its confidence
  # (0.64) was below its minimum confidence of 0.8"). Read back from the notes
  # the judging path writes into the explanation; nil for a judgement that is
  # rateable or wasn't made by an AI judge.
  def unrateable_reason
    return unless unrateable && user&.ai_judge?

    text = explanation.to_s
    # An escalated judgement's explanation opens with a note quoting the
    # judgement it answers (RunJudgeJudyJob#escalation_note); that judge's
    # reason isn't this one's, so read only what follows it. Recognize the note by
    # its text: escalated_from_judgement_id goes NULL when that judgement is deleted.
    text = text.split("\n\n", 2).last.to_s if text.start_with?(ESCALATION_NOTE_PREFIX)
    if (floor = text.match(/\[confidence (\S+) is below this judge's minimum confidence of ([^,\]]+)/))
      "its confidence (#{floor[1]}) was below its minimum confidence of #{floor[2]}"
    elsif text.match?(JudgementFinalizer::OUT_OF_SCALE_ANNOTATION)
      "its rating wasn't one of the book's scale values"
    elsif text.start_with?(FAILED_CALL_PREFIX)
      'the call to the model failed'
    else
      'it gave no rating'
    end
  end

  def mark_unrateable
    self.unrateable = true
    self.rating = nil
  end

  def mark_unrateable!
    mark_unrateable
    save
  end

  def mark_judge_later
    self.judge_later = true
    self.rating = nil
  end

  def mark_judge_later!
    mark_judge_later
    save
  end

  # Based on a judgement, find the previous one made by the
  # same user, but prior to that judgement, or return the most recent judgement!
  def previous_judgement_made
    query_doc_pair.book.judgements.where(judgements: { user: user }).where(judgements: { updated_at: ...(updated_at.nil? ? DateTime.current : updated_at) }).reorder('judgements.updated_at DESC').first
  end

  private

  # A confidence is only true of the answer it came with: a save that gives this judgement a new
  # rating without also assigning a confidence (a person rating in a case, an API update) drops the
  # old one. Assigning the same value still counts, so a re-run that repeats both keeps it. A rating
  # cleared by mark_unrateable keeps its confidence -- that is what it was rejected for.
  #
  # Runs in after_validation, not before_save: before_save never fires when validation fails, so
  # a before_save callback would leave @confidence_assigned stuck true after a failed save,
  # wrongly suppressing this rule if the caller then retries on the same object. after_validation
  # always runs, pass or fail, so the tracking resets either way.
  def reset_confidence_tracking
    self[:confidence] = nil if will_save_change_to_rating? && !rating.nil? && !@confidence_assigned
    @confidence_assigned = false
  end

  def broadcast_judge_activity
    pair = QueryDocPair.find_by(id: query_doc_pair_id)
    JudgementSync.activity(pair.book, user) if pair && user
  end

  # user_id counts because the judge's kind decides which judgements a book's merge tiers use.
  def sync_case_ratings
    return unless destroyed? || previous_changes.keys.intersect?(%w[rating unrateable judge_later query_doc_pair_id user_id])
    return unless QueryDocPair.exists?(query_doc_pair_id)

    JudgementSync.changed(query_doc_pair_id)
  end
end
