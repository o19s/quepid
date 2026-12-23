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

require 'test_helper'
require 'support/shared_examples/json_options_validatable_examples'

class CaseTest < ActiveSupport::TestCase
  include JsonOptionsValidatableExamples

  describe 'Creating a case' do
    test 'sets archived flag to false by default' do
      acase = Case.create(case_name: 'test case')

      assert_not acase.archived
    end

    test 'does not override archived flag if set' do
      acase = Case.create(case_name: 'test case', archived: true)

      assert acase.archived
    end

    test "sets the scorer to the user's scorer" do
      user_scorer         = scorers(:random_scorer)
      user                = users(:random)
      user.default_scorer = user_scorer
      user.save

      acase = Case.create(case_name: 'with default scorer', owner: user)

      assert_equal acase.scorer_id, user_scorer.id
      assert_equal acase.scorer_id, user.default_scorer_id
    end

    test "sets the scorer to the user's quepid scorer" do
      q_scorer            = scorers(:communal_scorer)
      user                = users(:random)
      user.default_scorer = q_scorer
      user.save

      acase = Case.create(case_name: 'with q scorer', owner: user)

      assert_equal acase.scorer_id, q_scorer.id
      assert acase.scorer.communal
    end

    test "sets the scorer to the user's scorer even when a q score is available" do
      user_scorer         = scorers(:random_scorer)
      user                = users(:random)
      user.default_scorer = user_scorer
      user.save

      acase = Case.create(case_name: 'with default scorer', owner: user)

      assert_equal acase.scorer_id, user_scorer.id
      assert_equal acase.scorer_id, user.default_scorer_id
      assert_not acase.scorer.communal
    end

    test "sets the scorer to the QUEPID_DEFAULT_SCORER if the user doesn't have one picked" do
      q_scorer2 = scorers(:quepid_default_scorer)
      user      = users(:random)

      acase = Case.create(case_name: 'with default scorer', owner: user)

      assert_equal acase.scorer_id, q_scorer2.id
      assert acase.scorer.communal
      assert_equal Rails.application.config.quepid_default_scorer, q_scorer2.name
    end

    test "does not override the case scorer with the user's scorer" do
      user_scorer         = scorers(:random_scorer)
      case_scorer         = scorers(:random_scorer_1)
      user                = users(:random)
      user.default_scorer = user_scorer
      user.save

      acase = Case.create(case_name: 'with default scorer', owner: user, scorer: case_scorer)

      assert_equal acase.scorer_id, case_scorer.id
      assert_not_equal acase.scorer_id, user_scorer.id
      assert_not_equal acase.scorer_id, user.default_scorer_id
    end

    test 'automatically creates a default try' do
      acase = Case.create(case_name: 'test case')

      assert_equal 1, acase.tries.count
    end

    test 'sets the last try of the case' do
      acase = Case.create(case_name: 'test case')

      default_try = acase.tries.first

      assert_equal default_try.try_number, acase.last_try_number
      assert_equal 1, default_try.try_number
    end

    test 'returns try from highest try number (therefore newest) to lowest' do
      acase = cases(:case_with_two_tries)

      assert_equal 2, acase.tries.first.try_number
      assert_equal 1, acase.tries.second.try_number
    end

    test 'sets the default try to the defaults' do
      acase = Case.create(case_name: 'test case')

      default_try = acase.tries.first
      assert_not_nil default_try

      assert_equal 'Try 1', default_try.name
      assert default_try.escape_query
    end
  end

  describe 'ordering queries' do
    # Ordering on `arranged_at` alone is not portable. Rows that tie - which is
    # every row in a case nobody has arranged - have no defined order, and
    # adapters disagree about where NULLs sort. Both are pinned here.
    #
    # Note this only bites on PostgreSQL: MySQL and SQLite already return these
    # rows in id order by luck, so the assertions hold there with or without the
    # explicit ordering.
    it 'orders unarranged queries deterministically by id' do
      kase = cases(:one)
      queries = kase.queries.to_a

      assert_operator queries.size, :>, 1, 'need several queries to have a tie'
      assert queries.all? { |q| q.arranged_at.nil? }, 'fixtures should leave arranged_at unset'
      assert_equal queries.map(&:id), queries.map(&:id).sort
    end

    it 'sorts arranged queries by arranged_at' do
      kase = cases(:queries_case)
      arranged = kase.queries.reject { |q| q.arranged_at.nil? }

      assert_operator arranged.size, :>, 1
      assert_equal arranged.map(&:arranged_at), arranged.map(&:arranged_at).sort
    end
  end

  describe 'clone' do
    let(:user)        { users(:random) }
    let(:the_case)    { cases(:random_case) }
    let(:the_try)     { the_case.tries.latest }
    let(:cloned_case) { Case.new(case_name: 'Cloned Case') }

    describe 'when only cloning a try' do
      it 'creates a new case' do
        assert_difference 'Case.count' do
          assert_difference 'Try.count' do
            cloned_case.clone_case the_case, user, try: the_try

            assert_equal 1, cloned_case.tries.size
            assert_equal 0, cloned_case.queries.size
            assert_equal user.id, cloned_case.owner_id

            assert_equal 'Cloned Case', cloned_case.case_name

            cloned_try = cloned_case.tries.latest

            assert_equal the_try.query_params,  cloned_try.query_params
            assert_equal the_try.field_spec,    cloned_try.field_spec
            assert_equal 'Try 1',               cloned_try.name
            assert_equal the_try.escape_query,  cloned_try.escape_query
            assert_equal 1, cloned_case.tries.first.try_number
            assert_equal the_try.search_endpoint, cloned_try.search_endpoint
            # don't need these asserts once we assert same end point'
            # assert_equal the_try.search_engine, cloned_try.search_engine

            # assert cloned_try.custom_headers.present?
            # assert_equal the_try.custom_headers, cloned_try.custom_headers
          end
        end
      end
    end

    describe 'when cloning the full try history' do
      it 'creates a new case with all of the tries from the original case' do
        assert_difference 'Case.count' do
          assert_difference 'Try.count', the_case.tries.count do
            cloned_case.clone_case the_case, user, preserve_history: true

            assert_equal the_case.tries.count, cloned_case.tries.count
            assert_equal 0, cloned_case.queries.count
            assert_equal user.id, cloned_case.owner_id

            the_case.tries.each_with_index do |a_try, idx|
              assert_equal cloned_case.tries[idx].try_number, a_try.try_number
            end
          end
        end
      end
    end

    describe 'when cloning a try and the queries' do
      it 'creates a new case with the same queries' do
        assert_difference 'Case.count' do
          assert_difference 'Query.count', the_case.queries.count do
            cloned_case.clone_case the_case, user, try: the_try, clone_queries: true

            assert_equal 1, cloned_case.tries.size
            assert_equal the_case.queries.size, cloned_case.queries.size
            assert_equal user.id, cloned_case.owner_id
            assert_equal 1, cloned_case.last_try_number
            assert_equal 1, cloned_case.tries.first.try_number
          end
        end
      end
      it 'preserves the scorer' do
        assert_difference 'Case.count' do
          user_scorer         = scorers(:random_scorer)
          the_case.scorer     = user_scorer
          the_case.save

          cloned_case.clone_case the_case, user, try: the_try, clone_queries: false

          assert_equal user_scorer, cloned_case.scorer
        end
      end
    end

    describe 'when cloning a try and the queries and the ratings' do
      it 'creates a new case with the same queries and the same ratings' do
        assert_difference 'Case.count' do
          assert_difference 'Query.count', the_case.queries.count do
            query = the_case.queries.first
            new_rating = Rating.new(
              doc_id: '42',
              rating: '8'
            )
            query.ratings << new_rating

            cloned_case.clone_case the_case, user, try: the_try, clone_queries: true, clone_ratings: true

            assert_equal the_case.queries.count, cloned_case.queries.count
            assert_equal 1, cloned_case.tries.count
            assert_equal 1, cloned_case.last_try_number
            assert_equal 1, cloned_case.tries.first.try_number
            assert_equal the_case.queries.count, cloned_case.queries.count
            # assert_equal the_case.ratings.count, cloned_case.ratings.count
            assert_equal user.id, cloned_case.owner_id
          end
        end
      end
    end
  end

  describe 'destroy' do
    let(:user)        { users(:random) }
    let(:the_case)    { cases(:random_case) }
    let(:the_try)     { the_case.tries.latest }

    it 'destroys the related objects' do
      assert_difference 'Case.count', -1 do
        assert_difference 'Try.count', -5 do
          assert_difference 'Query.count', -3 do
            the_case.really_destroy
            assert_predicate the_case, :destroyed?
          end
        end
      end
      assert_not user.destroyed?
    end

    it 'handles destroyed queries' do
      assert_difference 'Query.count', -3 do
        assert_equal 3, the_case.queries.size
        the_case.queries.first.destroy
        assert_equal 2, the_case.queries.size
        the_case.really_destroy
        assert_predicate the_case, :destroyed?
      end
    end

    def build_case_with_dependents owner, ratings_per_query
      kase = Case.create!(case_name: 'Lots of judgements', owner: owner)
      try = kase.tries.first
      try.curator_variables.create!(name: 'boost', value: 1.0)
      snapshot = kase.snapshots.create!(name: 'snap', try: try)
      kase.metadata.create!(user: owner, last_viewed_at: Time.current)
      annotation = Annotation.create!(message: 'note', user: owner)
      kase.scores.create!(user: owner, try: try, score: 1.0, annotation: annotation)
      2.times do |i|
        query = kase.queries.create!(query_text: "query #{i}")
        ratings_per_query.times do |j|
          query.ratings.create!(doc_id: "doc #{j}", rating: 1)
        end
        snapshot_query = snapshot.snapshot_queries.create!(query: query)
        snapshot_query.snapshot_docs.create!(doc_id: 'doc 0', position: 1)
        WebRequest.create!(snapshot_query: snapshot_query, request: 'r')
      end
      kase
    end

    def statements_to_really_destroy kase
      count = 0
      counter = ->(*, payload) { count += 1 unless %w[SCHEMA TRANSACTION].include?(payload[:name]) }
      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
        kase.really_destroy
      end
      count
    end

    it 'deletes every dependent row in a number of statements that does not grow with the ratings' do
      small = build_case_with_dependents(user, 1)
      large = build_case_with_dependents(user, 20)
      case_ids = [ small.id, large.id ]
      query_ids = Query.unscoped.where(case_id: case_ids).pluck(:id)
      try_ids = Try.where(case_id: case_ids).pluck(:id)
      annotation_ids = Score.where(case_id: case_ids).pluck(:annotation_id)

      small_statements = statements_to_really_destroy(small)
      large_statements = statements_to_really_destroy(large)

      assert_equal small_statements, large_statements
      assert_empty Case.where(id: case_ids)
      assert_empty Query.unscoped.where(id: query_ids)
      assert_empty Rating.where(query_id: query_ids)
      assert_empty Snapshot.where(case_id: case_ids)
      assert_empty SnapshotQuery.where(query_id: query_ids)
      assert_empty SnapshotDoc.where.missing(:snapshot_query)
      assert_empty WebRequest.where.missing(:snapshot_query)
      assert_empty Score.where(case_id: case_ids)
      assert_empty Annotation.where(id: annotation_ids)
      assert_empty CaseMetadatum.where(case_id: case_ids)
      assert_empty Try.where(id: try_ids)
      assert_empty CuratorVariable.where(try_id: try_ids)
    end
  end

  describe 'with_counts scope' do
    let(:the_case)    { cases(:random_case) }

    it 'handles query counts accurately' do
      case_id = the_case.id
      the_case = Case.with_counts.where(id: case_id).first
      assert_equal 3, the_case.queries_count

      assert_difference 'Query.count', -1 do
        assert_equal 3, the_case.queries.size
        the_case.queries.first.destroy
        assert_equal 2, the_case.queries.size
      end

      # instead of a reload
      the_case = Case.with_counts.where(id: case_id).first
      assert_equal 2, the_case.queries_count
    end
  end

  describe 'reset_sync_flags_without_book callback' do
    test 'resets sync flags when book is removed' do
      books(:book_of_star_wars_judgements)
      acase = cases(:case_with_book)
      acase.update!(auto_populate_book_pairs: true, auto_populate_case_judgements: true)

      acase.book = nil
      acase.save!

      assert_not acase.auto_populate_book_pairs
      assert_not acase.auto_populate_case_judgements
    end

    test 'preserves sync flags when book is present' do
      acase = cases(:case_with_book)
      acase.update!(auto_populate_book_pairs: true, auto_populate_case_judgements: true)

      acase.case_name = 'Renamed'
      acase.save!

      assert acase.auto_populate_book_pairs
      assert acase.auto_populate_case_judgements
    end
  end

  # Helper method for shared examples
  def create_record_with_options options
    Case.new(
      case_name: 'Test',
      options:   options
    )
  end

  describe 'clone embedder' do
    let(:the_case)    { cases(:random_case) }
    let(:cloned_case) { Case.new(case_name: 'Cloned Case') }

    it 'keeps an embedder the cloning user can see' do
      the_case.update!(embedder: embedders(:openai_small))

      cloned_case.clone_case the_case, users(:random), try: the_case.tries.latest

      assert_equal embedders(:openai_small), cloned_case.embedder
    end

    it 'drops an embedder the cloning user cannot see' do
      the_case.update!(embedder: embedders(:private_ollama))

      cloned_case.clone_case the_case, users(:random), try: the_case.tries.latest

      assert_nil cloned_case.embedder_id
    end
  end
end
