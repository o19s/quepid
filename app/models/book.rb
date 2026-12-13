# frozen_string_literal: true

# == Schema Information
#
# Table name: books
#
#  id                          :bigint           not null, primary key
#  archived                    :boolean          default(FALSE), not null
#  judgement_merge_rule        :string(255)      default("quepid_classic"), not null
#  judgement_merge_tiers       :text(65535)
#  name                        :string(255)
#  rank_depth                  :integer
#  scale                       :string(255)
#  scale_with_labels           :text(65535)
#  scoring_guidelines          :text(65535)
#  show_rank                   :boolean          default(FALSE)
#  support_implicit_judgements :boolean
#  created_at                  :datetime         not null
#  updated_at                  :datetime         not null
#  owner_id                    :integer
#
# Indexes
#
#  index_books_owner_id  (owner_id)
#

#
# Indexes
#

#  index_books_owner_id                  (owner_id)
#
# Foreign Keys
#
#  fk_rails_...  (selection_strategy_id => selection_strategies.id)
#
require 'scale_serializer'

class Book < ApplicationRecord
  def find_or_initialize_query_doc_pair query_text:, doc_id:
    query_doc_pairs.find_or_initialize_by(query_text: query_text, doc_id: doc_id)
  end

  def find_or_create_query_doc_pair query_text:, doc_id:
    pair = find_or_initialize_query_doc_pair(query_text: query_text, doc_id: doc_id)
    pair.save if pair.new_record?
    pair
  end

  # Default scoring guidelines templates
  FOUR_POINT_GUIDELINES = <<~MARKDOWN
    **0 - Poor:** *Terrible results!* Clearly not desired. These are negative examples.
    **1 - Fair:** *Not what I'm looking for, but I see why.* Has some right words but misses the point.
    **2 - Good:** *Worth my time!* Provides partial or survey-level information.
    **3 - Perfect:** *Exactly what I need!* Reserved for targeted, exact results.

    [Judgement Rating Best Practices](https://github.com/o19s/quepid/wiki/Judgement-Rating-Best-Practices)
  MARKDOWN

  TWO_POINT_GUIDELINES = <<~MARKDOWN
    **0 - Irrelevant:** Not helpful. These are not the droids I'm looking for.
    **1 - Relevant:** Addresses some aspect of my information need.

    [Judgement Rating Best Practices](https://github.com/o19s/quepid/wiki/Judgement-Rating-Best-Practices)
  MARKDOWN
  # Associations
  # rubocop:disable-next Rails/HasAndBelongsToMany
  has_and_belongs_to_many :teams,
                          join_table: 'teams_books'

  belongs_to :owner,
             class_name: 'User', optional: true

  # belongs_to :ai_judge,
  #           class_name: 'User', optional: true
  #
  # has_many :users, dependent: :destroy
  # has_many :ai_judges, through: :ai_judges

  has_many :books_ai_judges, dependent: :destroy
  has_many :ai_judges, through: :books_ai_judges, source: :ai_judge

  has_many :query_doc_pairs, dependent: :delete_all, autosave: true

  has_many   :judgements,
             through: :query_doc_pairs

  # Deduplicating by id rather than SELECT DISTINCT over every user column: a
  # judge appears once per judgement, but `users` carries a json options
  # column, and comparing whole rows is both more work than the question needs
  # and something not every database can do.
  def judges
    User.where(id: judgements.reselect(:user_id).distinct)
  end

  has_many :cases, dependent: :nullify

  # The database deletes these with the book (and their runs and answers with
  # them), so no dependent: here.
  has_many :calibration_samples, inverse_of: :book, dependent: nil

  has_many :rated_query_doc_pairs, -> { has_judgements },
           class_name: 'QueryDocPair',
           dependent:  :destroy,
           inverse_of: :book

  has_many :metadata,
           class_name: 'BookMetadatum',
           dependent:  :destroy

  has_one_attached :import_file
  has_one_attached :export_file

  # Virtual attribute for form display - allows selecting a scorer to copy scale from
  attr_accessor :scorer_id

  # Transform scale from array to a string
  serialize :scale, coder: ScaleSerializer
  serialize :scale_with_labels, coder: JSON
  serialize :judgement_merge_tiers, coder: JSON

  # How the judgements on a query/doc pair become the rating cases read (JudgementMerger).
  enum :judgement_merge_rule, {
    quepid_classic: 'quepid_classic',
    mean:           'mean',
    median:         'median',
    min:            'min',
    max:            'max',
    majority:       'majority',
    first:          'first',
  }, prefix: true, validate: true

  after_destroy :delete_attachments

  # Scopes
  include ForUserScope

  scope :active, -> { where(archived: false) }
  scope :archived, -> { where(archived: true) }

  validates :name, presence: true

  # Custom validation to prevent scale changes but allow label changes
  validate :scale_cannot_be_changed_if_judgements_exist
  validate :judgement_merge_tiers_are_judge_kinds

  # Cases read the merged rating, so a new rule has to reach them.
  after_update_commit :sync_cases_with_judgements,
                      if: -> { saved_changes.keys.intersect?(%w[judgement_merge_rule judgement_merge_tiers]) }

  after_initialize do |book|
    book.scale = [] if book.scale.nil? || (book.scale.respond_to?(:empty?) && book.scale.empty?)
  end

  # Returns the appropriate default scoring guidelines based on the scale size
  def default_scoring_guidelines
    return TWO_POINT_GUIDELINES if 2 == scale&.length
    return FOUR_POINT_GUIDELINES if 4 == scale&.length

    # For other scales, return a generic template
    FOUR_POINT_GUIDELINES
  end

  # Returns the scoring guidelines, falling back to defaults if not set
  def effective_scoring_guidelines
    scoring_guidelines.presence || default_scoring_guidelines
  end

  # The scale a save leaves this book on: a new scale doesn't stick once judgements use the old one
  # (scale_cannot_be_changed_if_judgements_exist), so anything checked before saving checks this.
  def scale_after_save
    persisted? && scale_changed? && judgements.exists? ? scale_was : scale
  end

  def scale_list= value
    self.scale = value.split(',') if value.present?
  end

  # nil means no tiers: every judge counts.
  def judgement_merge_tiers_valid?
    tiers = judgement_merge_tiers
    tiers.nil? || (tiers.is_a?(Array) && tiers == tiers.uniq && (tiers - Judgement::JUDGE_KINDS).empty?)
  end

  # The tiers as the book form edits them: judge kinds joined by commas, e.g. "human,ai".
  def judgement_merge_tier_list= value
    self.judgement_merge_tiers = value.to_s.split(',').compact_blank.presence
  end

  def judgement_merge_tier_list
    judgement_merge_tiers&.join(',').to_s
  end

  def scale_list
    # rubocop:disable Style/SafeNavigation
    scale.join(',') unless scale.nil?
    # scale&.join(',')
    # rubocop:enable Style/SafeNavigation
  end

  scope :with_counts, -> {
                        select <<~SQL.squish
                          books.*,
                          (
                            SELECT COUNT(query_doc_pairs.id) FROM query_doc_pairs
                            WHERE book_id = books.id
                          ) AS query_doc_pairs_count
                        SQL
                      }

  def queries_count
    query_doc_pairs.select(:query_text).distinct.count
  end

  # Judgements per book for list pages, in one grouped query. Books without
  # judgements are absent from the returned hash.
  def self.judgements_count_by_book_id book_ids
    Judgement.joins(:query_doc_pair).where(query_doc_pairs: { book_id: book_ids })
      .group('query_doc_pairs.book_id').count
  end

  # Cases per book for list pages, in one grouped query.
  def self.cases_count_by_book_id book_ids
    Case.where(book_id: book_ids).group(:book_id).count
  end

  # Book-level cap on how deep (by QueryDocPair#position, 1-indexed, lower =
  # higher-ranked) judging and coverage metrics look. A nil depth means
  # unlimited - matches how position itself is nullable/unranked today.
  # Defaults to this book's own rank_depth, but callers (e.g. the bulk judging
  # screen) can pass an explicit depth to override it for one request without
  # duplicating this filter.
  def query_doc_pairs_within_rank_depth depth = rank_depth
    depth.present? ? query_doc_pairs.where(position: ..depth) : query_doc_pairs
  end

  # Per-judge activity stats (sparkline of daily counts, total count, last
  # judged timestamp) for the given user ids, in a constant number of queries
  # regardless of how many judges are asked for. Shared by the book overview
  # page, the per-judge overview page, and the live activity broadcast so
  # they can't drift out of sync with each other.
  def judge_activity_for user_ids, days: 7
    return {} if user_ids.blank?

    start_date = (days - 1).days.ago.to_date
    daily_counts = judgements
      .where(user_id: user_ids)
      .where(judgements: { updated_at: start_date.beginning_of_day.. })
      .group(:user_id, Arel.sql('DATE(judgements.updated_at)'))
      .count
      .transform_keys { |uid, day| [ uid, day.to_date ] } # SQLite returns DATE() as a String
    totals = judgements.where(user_id: user_ids).group(:user_id).count
    last_ats = judgements.where(user_id: user_ids).group(:user_id).maximum(:updated_at)

    user_ids.index_with do |uid|
      sparkline = (days - 1).downto(0).map do |days_ago|
        date = days_ago.days.ago.to_date
        # Not %a (weekday name) - repeats and collides once the window exceeds 7 days.
        { date: date.strftime('%b %-d'), count: daily_counts[[ uid, date ]] || 0 }
      end
      { sparkline: sparkline, count: totals[uid] || 0, last_judged_at: last_ats[uid] }
    end
  end

  # The Turbo Streams channel the book overview page's Judge Activity table
  # subscribes to (books/show.html.erb) and every job that broadcasts a
  # judgement-related update re-renders into. Single source of truth so the
  # channel name can't drift between the view and its broadcasters.
  def judgements_broadcast_channel
    "book_#{id}_judgements"
  end

  # Calibration runs' progress (CalibrationRunJob).
  def calibrations_broadcast_channel
    "book_#{id}_calibrations"
  end

  # The judges this book's assigned AI judges wake when unsure, following
  # each link to the end of its chain (A -> B -> C gives B and C). An on-call
  # judge is never in `ai_judges`: the escalation link on the judge, not an
  # assignment, is what puts it to work on this book
  # (docs/todo/escalating_judges.md D3).
  def on_call_ai_judges
    found = {}
    frontier = ai_judges.where.not(escalates_to_id: nil).pluck(:escalates_to_id)
    while frontier.any?
      judges = AiJudge.where(id: frontier - found.keys).to_a
      judges.each { |judge| found[judge.id] = judge }
      frontier = judges.filter_map(&:escalates_to_id) - found.keys
    end
    found.values
  end

  # An AI judge that works on this book, assigned or on call; nil otherwise.
  def working_ai_judge id
    ai_judges.find_by(id: id) || on_call_ai_judges.index_by(&:id)[id.to_i]
  end

  # One row per judge for the book overview's Judge Activity table: every
  # human judge who has judged anything, plus every assigned or on-call AI
  # judge (shown even at zero judgements, since being assigned or on call is
  # itself worth showing).
  # Shared by the initial page render and the live broadcast (which
  # re-renders the whole table on every change) so a judge's row is never
  # missing just because it didn't exist yet when a viewer's page loaded.
  def judge_activity_rows days: 30
    on_call_ids = on_call_ai_judges.map(&:id)
    assigned_ids = ai_judges.pluck(:id)
    judge_ids = (judgements.where.not(user_id: nil).distinct.pluck(:user_id) + assigned_ids + on_call_ids).uniq
    return [] if judge_ids.empty?

    actively_judging_ids = RunJudgeJudyJob.actively_judging_user_ids(self).to_set
    judges_by_id = User.where(id: judge_ids).index_by(&:id)
    activity = judge_activity_for(judge_ids, days: days)
    auto_run_ids = books_ai_judges.auto_run.pluck(:user_id).to_set
    wakes = AiJudge.escalation_target_names(judge_ids)
    labels = judge_label_counts(judge_ids)

    rows = judge_ids.filter_map do |uid|
      judge = judges_by_id[uid]
      next unless judge

      stats = activity.fetch(uid, { sparkline: [], count: 0, last_judged_at: nil })
      { judge: judge, sparkline: stats[:sparkline], last_judged_at: stats[:last_judged_at],
        count: stats[:count], actively_judging: actively_judging_ids.include?(uid),
        auto_run: auto_run_ids.include?(uid), on_call: on_call_ids.include?(uid),
        assigned: assigned_ids.include?(uid), wakes: wakes[uid], labels: labels[uid] }
    end

    rows.sort_by { |row| row[:judge].fullname }
  end

  # Same shape as one entry from judge_activity_rows, computed without the
  # book-wide joins judge_activity_rows needs to build every row at once -
  # the live per-judgement broadcast (BroadcastJudgeActivityJob) only ever
  # needs to refresh the one judge who just judged, not reload every judge
  # on the book to throw away every row but one. Returns nil if that judge
  # doesn't qualify for a row at all (see judge_activity_rows) - same
  # "shouldn't normally happen" case its caller already falls back on.
  def judge_activity_row_for judge, days: 30
    on_call = judge.ai_judge? && on_call_for?(judge)
    assigned = ai_judges.exists?(id: judge.id)
    return nil unless on_call || assigned || judgements.exists?(user_id: judge.id)

    activity = judge_activity_for([ judge.id ], days: days).fetch(judge.id)
    auto_run = books_ai_judges.where(user_id: judge.id).pick(:auto_run) || false
    actively_judging = RunJudgeJudyJob.actively_judging_user_ids(self).include?(judge.id)

    { judge: judge, sparkline: activity[:sparkline], last_judged_at: activity[:last_judged_at],
      count: activity[:count], actively_judging: actively_judging, auto_run: auto_run,
      on_call: on_call, assigned: assigned, wakes: AiJudge.escalation_target_names([ judge.id ])[judge.id],
      labels: judge_label_counts([ judge.id ])[judge.id] }
  end

  # How each judge's judgements on this book split: a count per rating, plus :unrateable,
  # :judge_later and :error (an unrateable judgement whose call to the model failed).
  # Every judge maps to a hash that answers 0 for a key it has no judgements under.
  def judge_label_counts judge_ids
    counts = Hash.new { |hash, uid| hash[uid] = Hash.new(0) }
    failed_call = Judgement.arel_table[:explanation].matches("#{Judgement::FAILED_CALL_PREFIX}%")
    grouped = judgements.where(user_id: judge_ids).group(:user_id, :rating, :unrateable, :judge_later, failed_call).count

    grouped.each do |(uid, rating, unrateable, judge_later, failed), n|
      key = if judge_later then :judge_later
            elsif unrateable && ActiveModel::Type::Boolean.new.cast(failed) then :error
            elsif unrateable then :unrateable
            else rating.to_i
            end
      counts[uid][key] += n
    end

    counts
  end

  # The judgements a calibration can sample from (docs/todo/judge_calibration.md C2).
  def calibration_eligible_judgements
    judgements.rateable
      .where.not(user_id: nil)
      .where(rating: scale)
      .where(query_doc_pair_id: query_doc_pairs_within_rank_depth.select(:id))
  end

  # The judges a calibration can compare against, each with how many pairs it
  # could sample (the judge's rateable judgements, on the book's scale, within
  # rank_depth) and how many queries it rated the whole top list of
  # (docs/todo/judge_calibration.md C2). Anonymous judgements are left out,
  # since they don't come from one judge. Sorted by name.
  def calibration_references
    rated = calibration_eligible_judgements.pluck(:user_id, :query_doc_pair_id)
      .group_by(&:first).transform_values { |rows| rows.to_set(&:last) }
    top_lists = calibration_top_lists
    references = User.where(id: rated.keys).map do |user|
      pairs = rated[user.id]
      complete = top_lists.count { |_, ids| ids.all? { |id| pairs.include?(id) } }
      { judge: user, eligible_pairs: pairs.size, complete_queries: complete }
    end
    references.sort_by { |reference| reference[:judge].fullname }
  end

  # Each query's top list: its pairs within rank_depth that have a position,
  # lowest position first, at most depth of them. { query_text => [pair ids] }
  def calibration_top_lists depth: CalibrationSample::QUERY_DEPTH
    query_doc_pairs_within_rank_depth.where.not(position: nil)
      .order(:query_text, :position, :id)
      .pluck(:query_text, :id)
      .group_by(&:first)
      .transform_values { |rows| rows.first(depth).map(&:last) }
  end

  # The top lists reference rated every pair of, eligibly.
  def calibration_complete_queries reference
    rated = calibration_eligible_judgements.where(user_id: reference.id).pluck(:query_doc_pair_id).to_set
    calibration_top_lists.select { |_, ids| ids.all? { |id| rated.include?(id) } }
  end

  # Not proud of this method, but it's the only way I can get the dependent
  # objects of a Book to actually delete!
  # Otherwise our foreign key on judgements to query_doc_pairs gets violated with
  # a book.destroy method.
  def really_destroy
    Judgement.joins(:query_doc_pair)
      .where(query_doc_pairs: { book_id: id })
      .delete_all
    query_doc_pairs.delete_all
    destroy
  end

  private

  # Same membership on_call_ai_judges answers (is `judge` reachable from an
  # assigned judge by following escalates_to links), but walked backward from
  # this one judge via escalated_from instead of forward from every assigned
  # judge - judge_activity_row_for calls this once per judgement broadcast
  # during a bulk AI judging run, so its cost should track this judge's own
  # (typically shallow) escalation chain, not the whole book's.
  def on_call_for? judge
    assigned_ids = ai_judges.pluck(:id).to_set
    seen = Set.new([ judge.id ])
    frontier = judge.escalated_from.to_a
    until frontier.empty?
      return true if frontier.any? { |j| assigned_ids.include?(j.id) }

      seen.merge(frontier.map(&:id))
      frontier = frontier.flat_map(&:escalated_from).reject { |j| seen.include?(j.id) }
    end
    false
  end

  # Validates that scale values cannot be changed if judgements exist
  # but allows changing scale_with_labels for the same scale
  def scale_cannot_be_changed_if_judgements_exist
    return if scale_after_save == scale

    errors.add(:scale, "cannot be changed when judgements exist. Current judgements use scale #{scale_was.inspect}")
  end

  def judgement_merge_tiers_are_judge_kinds
    return if judgement_merge_tiers_valid?

    errors.add(:judgement_merge_tiers, "must list each of #{Judgement::JUDGE_KINDS.to_sentence} at most once")
  end

  def sync_cases_with_judgements
    UpdateCaseJob.perform_later(self)
  end

  def delete_attachments
    import_file.purge_later
    export_file.purge_later
  end
end
