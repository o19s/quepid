# frozen_string_literal: true

# == Schema Information
#
# Table name: cases
#
#  id                            :integer          not null, primary key
#  archived                      :boolean
#  auto_populate_book_pairs      :boolean          default(FALSE), not null
#  auto_populate_case_judgements :boolean          default(TRUE), not null
#  case_name                     :string(191)
#  last_try_number               :integer
#  nightly                       :boolean
#  options                       :json
#  public                        :boolean
#  created_at                    :datetime         not null
#  updated_at                    :datetime         not null
#  book_id                       :integer
#  embedder_id                   :bigint
#  owner_id                      :integer
#  scorer_id                     :integer
#
# Indexes
#
#  idx_owner_archived          (owner_id,archived)
#  index_cases_book_id         (book_id)
#  index_cases_on_embedder_id  (embedder_id)
#  index_cases_on_owner_id     (owner_id)
#
# Foreign Keys
#
#  cases_ibfk_1  (owner_id => users.id)
#

class Case < ApplicationRecord
  # Associations
  # too late now!
  # rubocop:disable-next Rails/HasAndBelongsToMany
  has_and_belongs_to_many :teams,
                          join_table: 'teams_cases'

  belongs_to :scorer, optional: true

  # Turns each query's text into a vector (stored in the query's options as
  # query_vec). Optional, and set per case only -- books have none.
  belongs_to :embedder, optional: true

  belongs_to :owner,
             class_name: 'User', optional: true

  has_many   :tries,     -> { order(try_number: :desc) },
             dependent:  :destroy,
             inverse_of: :case

  has_many   :metadata,
             class_name: 'CaseMetadatum',
             dependent:  :destroy

  # `arranged_at` is nullable, and two things about ordering on it are not
  # portable. Adapters disagree on where NULLs land - MySQL and SQLite sort
  # them first under ASC, PostgreSQL sorts them last - so nullness is ordered
  # explicitly (`IS NULL` yields 0/1 or false/true, so DESC keeps nulls first,
  # which is what MySQL has always done here). And rows that tie, including
  # every row when none of them are arranged, have no defined order at all
  # without a tie breaker; MySQL happens to return them by id, so say so.
  # rubocop:disable-next Rails/InverseOf
  has_many   :queries,
             -> { order(Arel.sql('queries.arranged_at IS NULL DESC'), arranged_at: :asc, id: :asc) },
             autosave:  true,
             dependent: :destroy

  has_many   :ratings,
             through: :queries

  has_many   :scores, -> { order(updated_at: :desc) },
             dependent:  :destroy,
             inverse_of: :case

  # List endpoints use LatestCaseScores to restrict preloads to one row per case.
  # The scores association owns deletion; this association only reads the latest row.
  # rubocop:disable-next Rails/HasManyOrHasOneDependent
  has_one :latest_score, -> {
    order(updated_at: :desc, created_at: :desc, id: :desc)
  }, class_name: 'Score', inverse_of: :case

  has_many   :snapshots,
             dependent: :destroy

  has_many   :annotations,
             through:   :scores,
             dependent: :destroy

  belongs_to :book, optional: true

  # Validations
  validates :case_name, presence: true
  validates :options, json_format: true, allow_blank: true
  validates_with ScorerExistsValidator

  # Callbacks
  after_initialize  :set_scorer
  before_save       :reset_sync_flags_without_book
  after_create      :add_default_try

  after_initialize do |c|
    c.archived = false if c.archived.nil?
  end

  # Concerns

  # Scopes
  include ForUserScope

  scope :not_archived, -> { where(archived: [ false, nil ]) }

  scope :active, -> { where(archived: false) }
  scope :archived, -> { where(archived: true) }

  scope :public_cases, -> { where(public: true) }

  scope :nightly_run, -> { where(nightly: true) }

  # load up the queries count for the case, alternative to counter_cache
  scope :with_counts, -> {
                        select <<~SQL.squish
                          cases.*,
                          (
                            SELECT COUNT(queries.id) FROM queries
                            WHERE case_id = cases.id
                          ) AS queries_count
                        SQL
                      }

  # Ratings per case for list pages, in one grouped query. Cases without
  # ratings are absent from the returned hash.
  def self.ratings_count_by_case_id case_ids
    Rating.joins(:query).where(queries: { case_id: case_ids }).group('queries.case_id').count
  end

  # Not proud of this method, but it's the only way I can get the dependent
  # objects of a Case to actually delete!
  #
  # The bulky dependents (ratings, snapshot queries and docs, queries, scores,
  # tries) are removed with set-based deletes, so the number of statements does
  # not grow with the number of ratings. Snapshots are still destroyed one by
  # one so their attached snapshot files get purged.
  def really_destroy
    transaction do
      case_queries = ::Query.where(case_id: id)
      case_tries = Try.where(case_id: id)

      delete_snapshot_rows case_queries.select(:id)
      snapshots.destroy_all

      Rating.where(query_id: case_queries.select(:id)).delete_all
      case_queries.delete_all
      delete_score_rows
      CaseMetadatum.where(case_id: id).delete_all
      CuratorVariable.where(try_id: case_tries.select(:id)).delete_all
      case_tries.delete_all

      destroy
    end
  end

  # rubocop:disable Metrics/ParameterLists
  def clone_case original_case, user, try: nil, clone_queries: false, clone_ratings: false, preserve_history: false
    transaction do
      self.owner = user

      if preserve_history
        original_case.tries.each do |a_try|
          clone_try(a_try, true)
        end
      elsif try
        clone_try(try, false)
      end

      self.last_try_number = tries.first.try_number
      if clone_queries
        original_case.queries.each do |query|
          clone_query query, clone_ratings
        end
      end

      self.scorer = original_case.scorer
      # Only an embedder the cloning user can see: otherwise the clone would spend
      # an API key that was never shared with them.
      self.embedder = original_case.embedder if user.embedders_involved_with.exists?(id: original_case.embedder_id)

      save!
    end
  end

  # rubocop:enable Metrics/ParameterLists
  def mark_archived
    self.archived = true
  end

  def mark_archived!
    mark_archived
    save
  end

  def public?
    true == public
  end

  def mark_public
    self.public = true
  end

  def mark_private
    self.public = false
  end

  def mark_public!
    mark_public
    save
  end

  def rearrange_queries
    Arrangement::List.sequence queries
  end

  def last_score
    return latest_score if association(:latest_score).loaded?

    scores.last_one
    # scores.last
    # scores.first
  end

  def first_score
    scores.last
  end

  def public_id
    Rails.application.message_verifier('magic').generate(id)
  end

  private

  # Looked up in two queries rather than one OR: MySQL cannot use an index for
  # an OR of IN subqueries, so the combined form scans all of snapshot_queries.
  # Ids are plucked because MySQL cannot delete from a table it subqueries.
  def delete_snapshot_rows query_ids
    snapshot_query_ids = SnapshotQuery.where(snapshot_id: snapshots.select(:id)).pluck(:id) |
                         SnapshotQuery.where(query_id: query_ids).pluck(:id)

    SnapshotDoc.where(snapshot_query_id: snapshot_query_ids).delete_all
    WebRequest.where(snapshot_query_id: snapshot_query_ids).delete_all
    SnapshotQuery.where(id: snapshot_query_ids).delete_all
  end

  def delete_score_rows
    case_scores = Score.where(case_id: id)
    annotation_ids = case_scores.where.not(annotation_id: nil).pluck(:annotation_id)
    case_scores.delete_all
    Annotation.where(id: annotation_ids).delete_all
  end

  def reset_sync_flags_without_book
    return if book_id.present?

    self.auto_populate_book_pairs = false
    self.auto_populate_case_judgements = false
  end

  def set_scorer
    return if scorer_id.present?

    self.scorer = if owner&.default_scorer
                    owner.default_scorer
                  else
                    Scorer.system_default_scorer
                  end
  end

  def add_default_try
    return unless tries.empty?

    try_number  = (last_try_number || 0) + 1
    the_try     = tries.create(try_number: try_number)
    the_try.case = self
    tries << the_try
    update last_try_number: the_try.try_number
  end

  def clone_try the_try, preserve_history
    new_try = the_try.dup
    new_try.try_number = preserve_history ? the_try.try_number : 1
    tries << new_try

    the_try.curator_variables.each do |a_curator_variable|
      new_curator_variable = CuratorVariable.new(
        name:  a_curator_variable.name,
        value: a_curator_variable.value
      )
      new_try.curator_variables << new_curator_variable
    end
  end

  def clone_query query, clone_ratings
    new_query = query.dup

    if clone_ratings
      query.ratings.each do |rating|
        new_rating = Rating.new(
          doc_id: rating.doc_id,
          rating: rating.rating,
          query:  new_query
        )
        new_query.ratings << new_rating
      end
    end

    queries << new_query
  end
end
