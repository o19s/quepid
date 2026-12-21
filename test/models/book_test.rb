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
require 'test_helper'

class BookTest < ActiveSupport::TestCase
  describe 'name' do
    test 'is required' do
      book = Book.new name: ''

      assert_not book.valid?
      assert_predicate book.errors[:name], :present?
    end
  end

  describe 'archive functionality' do
    let(:active_book)   { books(:james_bond_movies) }
    let(:archived_book) { books(:archived_book) }

    test 'sets archived flag to false by default' do
      book = Book.create(name:              'test book',
                         scale:             [ 0, 1, 2, 3 ],
                         scale_with_labels: { '0' => 'Poor', '1' => 'Fair', '2' => 'Good', '3' => 'Great' })

      assert_not book.archived
    end

    test 'does not override archived flag if set' do
      book = Book.create(name: 'test book', archived: true,
                         scale: [ 0, 1, 2, 3 ],
                         scale_with_labels: { '0' => 'Poor', '1' => 'Fair', '2' => 'Good', '3' => 'Great' })

      assert book.archived
    end

    test 'active scope returns only non-archived books' do
      active_books = Book.active

      assert_includes active_books, active_book
      assert_not_includes active_books, archived_book
    end

    test 'archived scope returns only archived books' do
      archived_books = Book.archived

      assert_includes archived_books, archived_book
      assert_not_includes archived_books, active_book
    end
  end

  describe 'returning books for a user' do
    let(:user)                  { users(:random) }
    let(:team)                  { teams(:shared) }
    let(:book1)                 { books(:james_bond_movies) }
    let(:book2)                 { books(:empty_book) }

    # think about the impact of counter cache on query doc pairs
    it 'has some query_doc_pairs' do
      assert_equal 7, book1.query_doc_pairs.size
      assert_equal 'GeorgeLazenby', book1.query_doc_pairs.first.doc_id
    end
  end

  describe 'judges' do
    let(:book) { books(:james_bond_movies) }
    let(:judge) { users(:random) }

    it 'returns each judge once however many judgements they made' do
      pairs = book.query_doc_pairs.limit(3)
      assert_operator pairs.size, :>, 1, 'need several pairs to create duplicates'

      pairs.each do |pair|
        Judgement.find_or_create_by!(query_doc_pair: pair, user: judge) { |j| j.rating = 1 }
      end

      judge_ids = book.judges.map(&:id)

      assert_includes judge_ids, judge.id
      assert_equal judge_ids, judge_ids.uniq
    end

    it 'returns a relation so callers can chain onto it' do
      assert_kind_of ActiveRecord::Relation, book.judges
    end

    it 'is empty for a book nobody has judged' do
      assert_empty books(:empty_book).judges
    end
  end

  describe 'judge_activity_for' do
    let(:book) { books(:james_bond_movies) }
    let(:pairs) { book.query_doc_pairs.first(3) }

    it "counts each day of a judge's sparkline" do
      travel_to Time.utc(2026, 6, 15, 12) do
        pairs[0].judgements.create!(user: users(:matt), rating: 1)
        pairs[1].judgements.create!(user: users(:matt), rating: 0, updated_at: 2.days.ago)
        pairs[2].judgements.create!(user: users(:matt), rating: 1, updated_at: 2.days.ago)
        pairs[0].judgements.create!(user: users(:jane), rating: 1, updated_at: 6.days.ago)

        activity = book.judge_activity_for([ users(:matt).id, users(:jane).id ], days: 7)

        assert_equal [ 0, 0, 0, 0, 2, 0, 1 ], activity[users(:matt).id][:sparkline].pluck(:count)
        assert_equal [ 1, 0, 0, 0, 0, 0, 0 ], activity[users(:jane).id][:sparkline].pluck(:count)
      end
    end

    it 'leaves a judgement older than the window out of the sparkline but not the total' do
      travel_to Time.utc(2026, 6, 15, 12) do
        pairs[0].judgements.create!(user: users(:matt), rating: 1, updated_at: 7.days.ago)
        pairs[1].judgements.create!(user: users(:matt), rating: 1, updated_at: 6.days.ago)

        activity = book.judge_activity_for([ users(:matt).id ], days: 7)[users(:matt).id]

        assert_equal [ 1, 0, 0, 0, 0, 0, 0 ], activity[:sparkline].pluck(:count)
        assert_equal 2, activity[:count]
      end
    end
  end

  describe 'judge_activity_rows' do
    let(:book) { books(:james_bond_movies) }

    it 'is empty for a book with no judgements and no assigned AI judges' do
      assert_empty books(:empty_book).judge_activity_rows
    end

    it 'includes a human judge once they have judged something' do
      book.query_doc_pairs.first.judgements.create!(user: users(:matt), rating: 1)

      row = book.judge_activity_rows.find { |r| r[:judge] == users(:matt) }

      assert_not_nil row
      assert_equal 1, row[:count]
    end

    it 'includes an assigned AI judge even with zero judgements' do
      star_wars_book = books(:book_of_star_wars_judgements)
      star_wars_book.ai_judges << users(:judge_judy)

      row = star_wars_book.judge_activity_rows.find { |r| r[:judge] == users(:judge_judy) }

      assert_not_nil row
      assert_equal 0, row[:count]
    end

    it 'sorts rows by judge full name' do
      book.query_doc_pairs.first.judgements.create!(user: users(:jane), rating: 1)
      book.query_doc_pairs.limit(2).last.judgements.create!(user: users(:doug), rating: 1)

      names = book.judge_activity_rows.map { |row| row[:judge].fullname }

      assert_equal names.sort, names
    end
  end

  describe 'on_call_ai_judges' do
    let(:book) { books(:book_of_star_wars_judgements) }
    let(:middle) { AiJudge.create!(name: 'Middle') }
    let(:top) { AiJudge.create!(name: 'Top') }

    it 'follows each assigned judge to the end of its chain, without the judges being assigned' do
      middle.update!(escalates_to: top)
      users(:judge_judy).update!(escalates_to: middle)
      book.ai_judges << users(:judge_judy)

      assert_equal [ middle, top ].sort_by(&:id), book.on_call_ai_judges.sort_by(&:id)
    end

    it 'is empty when no assigned judge wakes anybody' do
      book.ai_judges << users(:judge_judy)

      assert_empty book.on_call_ai_judges
    end

    it 'lists an on-call judge in the activity rows before it has judged anything' do
      users(:judge_judy).update!(escalates_to: top)
      book.ai_judges << users(:judge_judy)

      row = book.judge_activity_rows.find { |r| r[:judge] == top }

      assert_not_nil row
      assert row[:on_call]
      assert_equal 0, row[:count]
    end
  end

  describe 'working_ai_judge' do
    let(:book) { books(:book_of_star_wars_judgements) }
    let(:top) { AiJudge.create!(name: 'Top') }

    it 'finds an assigned judge and an on-call judge, from a param string or an id' do
      users(:judge_judy).update!(escalates_to: top)
      book.ai_judges << users(:judge_judy)

      assert_equal users(:judge_judy), book.working_ai_judge(users(:judge_judy).id.to_s)
      assert_equal top, book.working_ai_judge(top.id.to_s)
      assert_equal top, book.working_ai_judge(top.id)
    end

    it 'is nil for a judge that neither works on the book nor is woken by one that does' do
      assert_nil book.working_ai_judge(top.id)
      assert_nil book.working_ai_judge(nil)
    end
  end

  describe 'judge_label_counts' do
    let(:book) { books(:james_bond_movies) }

    it 'counts each rating, unrateable, judge later and failed calls separately' do
      pairs = book.query_doc_pairs.first(6)
      pairs[0].judgements.create!(user: users(:matt), rating: 1)
      pairs[1].judgements.create!(user: users(:matt), rating: 1)
      pairs[2].judgements.create!(user: users(:matt), rating: 0)
      pairs[3].judgements.create!(user: users(:matt), unrateable: true, explanation: 'BOOM: API request failed: 500')
      pairs[4].judgements.create!(user: users(:matt), judge_later: true)
      pairs[5].judgements.create!(user: users(:matt), unrateable: true, explanation: 'Not enough context.')

      counts = book.judge_label_counts([ users(:matt).id ])[users(:matt).id]

      assert_equal({ 1 => 2, 0 => 1, error: 1, judge_later: 1, unrateable: 1 }, counts)
    end

    describe 'for an on-call judge' do
      let(:on_call) { AiJudge.create!(name: 'On Call') }
      let(:source) do
        book.query_doc_pairs.first.judgements.create!(user: users(:judge_judy), unrateable: true, explanation: 'BOOM: API request failed: 500')
      end

      def labels_for explanation
        source.query_doc_pair.judgements.create!(user: on_call, unrateable: true, explanation: explanation,
                                                 escalated_from_judgement: source)
        book.judge_label_counts([ on_call.id ])[on_call.id]
      end

      it 'counts a failed call after the escalation note as an error' do
        assert_equal({ error: 1 }, labels_for("Escalated from Judge Judy, whose answer was unrateable: Not enough context.\n\nBOOM: API request failed: 500"))
      end

      it 'does not count the failed call quoted in the escalation note' do
        assert_equal({ unrateable: 1 }, labels_for("Escalated from Judge Judy, whose answer was unrateable: BOOM: API request failed: 500\n\nNot enough context."))
      end

      it 'does not count a later paragraph after the escalation note as a failed call' do
        assert_equal({ unrateable: 1 }, labels_for("Escalated from Judge Judy, whose answer was unrateable: Not enough context.\n\nNo idea.\n\nBOOM: is in the title."))
      end

      it 'still counts the error once the judgement it answered has been deleted' do
        labels_for("Escalated from Judge Judy, whose answer was unrateable: Not enough context.\n\nBOOM: API request failed: 500")
        Judgement.where(id: source.id).delete_all

        assert_nil book.judgements.find_by!(user: on_call).escalated_from_judgement_id
        assert_equal({ error: 1 }, book.judge_label_counts([ on_call.id ])[on_call.id])
      end
    end

    it 'does not count a later paragraph of an explanation as a failed call' do
      book.query_doc_pairs.first.judgements.create!(user: users(:matt), unrateable: true, explanation: "No idea.\n\nBOOM: is in the title.")

      assert_equal({ unrateable: 1 }, book.judge_label_counts([ users(:matt).id ])[users(:matt).id])
    end

    it 'answers zero for a judge with no judgements' do
      assert_equal 0, book.judge_label_counts([ users(:matt).id ])[users(:matt).id][1]
    end
  end

  describe 'judge_activity_row_for' do
    let(:book) { books(:james_bond_movies) }

    it 'matches the row judge_activity_rows would compute for the same judge' do
      book.query_doc_pairs.first.judgements.create!(user: users(:matt), rating: 1)

      row = book.judge_activity_row_for(users(:matt))
      all_rows_row = book.judge_activity_rows.find { |r| r[:judge] == users(:matt) }

      assert_equal all_rows_row, row
    end

    it 'is nil for a human judge who has not judged anything in this book' do
      assert_nil book.judge_activity_row_for(users(:matt))
    end

    it 'is present for an assigned AI judge even with zero judgements' do
      star_wars_book = books(:book_of_star_wars_judgements)
      star_wars_book.ai_judges << users(:judge_judy)

      row = star_wars_book.judge_activity_row_for(users(:judge_judy))

      assert_not_nil row
      assert_equal 0, row[:count]
    end

    it 'is present, and on call, for a judge an assigned judge wakes' do
      star_wars_book = books(:book_of_star_wars_judgements)
      on_call_judge = AiJudge.create!(name: 'On Call')
      users(:judge_judy).update!(escalates_to: on_call_judge)
      star_wars_book.ai_judges << users(:judge_judy)

      assert star_wars_book.judge_activity_row_for(on_call_judge)[:on_call]
      assert_equal star_wars_book.judge_activity_rows.find { |r| r[:judge] == users(:judge_judy) },
                   star_wars_book.judge_activity_row_for(users(:judge_judy))
    end
  end

  describe 'sampling random query doc pairs' do
    let(:user) { users(:random) }
    let(:book) { books(:book_of_star_wars_judgements) }

    it 'returns a random query doc pair' do
      query_doc_pair_1 = book.query_doc_pairs.create query_text: 'star wars', doc_id: 'rogue_one'
      query_doc_pair_2 = book.query_doc_pairs.create query_text: 'star wars', doc_id: 'solo_story'

      random_query_doc_pair = SelectionStrategy.random_query_doc_pair_for_multiple_judges(book, user)
      assert_not_nil random_query_doc_pair
      assert(random_query_doc_pair == query_doc_pair_1 || random_query_doc_pair == query_doc_pair_2)
    end

    it 'doesnt return a rated query doc pair' do
      query_doc_pair_1 = book.query_doc_pairs.create query_text: 'star wars', doc_id: 'rogue_one'
      query_doc_pair_2 = book.query_doc_pairs.create query_text: 'star wars', doc_id: 'solo_story'

      query_doc_pair_1.judgements.create rating: 2.0, user: user

      # only one of two is a candidate, so sampling will return it every time.
      random_query_doc_pair = SelectionStrategy.random_query_doc_pair_for_multiple_judges(book, user)
      assert_equal query_doc_pair_2, random_query_doc_pair

      random_query_doc_pair = SelectionStrategy.random_query_doc_pair_for_multiple_judges(book, user)
      assert_equal query_doc_pair_2, random_query_doc_pair
    end

    it 'returns nil if there are none left' do
      query_doc_pair_1 = book.query_doc_pairs.create query_text: 'star wars', doc_id: 'rogue_one'
      query_doc_pair_2 = book.query_doc_pairs.create query_text: 'star wars', doc_id: 'solo_story'

      query_doc_pair_1.judgements.create rating: 2.0, user: user
      query_doc_pair_2.judgements.create rating: 2.0, user: user

      random_query_doc_pair = SelectionStrategy.random_query_doc_pair_for_multiple_judges(book, user)
      assert_nil random_query_doc_pair
    end
  end

  describe 'lifecycle of attachment to a book' do
    let(:book) { books(:book_of_star_wars_judgements) }

    it 'deletes the attachment when the book is destroyed' do
      json_file = generate_json_file
      assert_not book.import_file.present?
      assert_not book.import_file.attached?
      book.import_file.attach(io: File.open(json_file.path), filename: 'data.json')
      assert_predicate book.import_file, :present?
      assert_predicate book.import_file, :attached?

      import_file = book.import_file

      book.really_destroy

      assert_nil import_file.download

      json_file.unlink # get rid of temp file
    end
  end

  def generate_json_file
    data = {
      key1: 'Lorem ipsum dolor sit amet',
      key2: 'consectetur adipiscing elit',
      key3: 'sed do eiusmod tempor incididunt',
    }

    file = Tempfile.new([ 'data', '.json' ])
    file.write(data.to_json)
    file.close

    file
  end

  describe 'scale validation' do
    test 'allows scale changes on books without judgements' do
      book = Book.create!(
        name:              'Test Book',
        scale:             [ 0, 1, 2, 3 ],
        scale_with_labels: { '0' => 'Poor', '1' => 'Fair', '2' => 'Good', '3' => 'Great' },
        owner:             users(:doug)
      )

      # Should be able to change scale when no judgements exist
      book.scale = [ 1, 2, 3, 4, 5 ]
      assert_predicate book, :valid?
      assert book.save
    end

    test 'prevents scale changes on books with judgements' do
      book = books(:james_bond_movies)
      original_scale = book.scale.dup

      # Create a query doc pair and judgement
      qdp = book.query_doc_pairs.create!(
        query_text:      'test query',
        doc_id:          'test_doc_1',
        document_fields: '{"title": "Test Document"}'
      )

      qdp.judgements.create!(
        user:   users(:doug),
        rating: 1
      )

      # Should not be able to change scale when judgements exist
      book.scale = [ 0, 1, 2, 3, 4 ]
      assert_not book.valid?
      assert_includes book.errors[:scale], "cannot be changed when judgements exist. Current judgements use scale #{original_scale.inspect}"
    end

    test 'allows label changes even with judgements' do
      book = books(:james_bond_movies)

      # Create a query doc pair and judgement
      qdp = book.query_doc_pairs.create!(
        query_text:      'test query',
        doc_id:          'test_doc_2',
        document_fields: '{"title": "Test Document"}'
      )

      qdp.judgements.create!(
        user:   users(:doug),
        rating: 1
      )

      # Should be able to change labels even with judgements
      book.scale_with_labels = { '0' => 'Terrible', '1' => 'Excellent' }
      assert_predicate book, :valid?
      assert book.save
    end

    test 'allows setting same scale values even with judgements' do
      book = books(:james_bond_movies)
      original_scale = book.scale.dup

      # Create a query doc pair and judgement
      qdp = book.query_doc_pairs.create!(
        query_text:      'test query',
        doc_id:          'test_doc_3',
        document_fields: '{"title": "Test Document"}'
      )

      qdp.judgements.create!(
        user:   users(:doug),
        rating: 1
      )

      # Should be able to set the same scale values
      book.scale = original_scale.dup
      assert_predicate book, :valid?
      assert book.save
    end
  end

  describe 'calibration_references' do
    let(:book) do
      Book.create!(name: 'Calibration Book', scale: [ 0, 1, 2, 3 ], rank_depth: 2, owner: users(:doug))
    end
    let(:pairs) { (1..3).map { |position| book.query_doc_pairs.create!(query_text: 'q', doc_id: "d#{position}", position: position) } }

    it 'counts each named judge\'s rateable, on-scale ratings within rank_depth' do
      pairs[0].judgements.create!(user: users(:matt), rating: 3)
      pairs[1].judgements.create!(user: users(:matt), rating: 0)
      pairs[2].judgements.create!(user: users(:matt), rating: 2) # below rank_depth
      pairs[0].judgements.create!(user: users(:doug), rating: 1.5) # off the scale
      pairs[1].judgements.create!(user: users(:doug), rating: 2)
      pairs[0].judgements.create!(user: users(:judge_judy), unrateable: true)
      pairs[1].judgements.create!(user: users(:judge_judy), judge_later: true)
      pairs[0].judgements.create!(user: nil, rating: 1) # anonymous

      counts = book.calibration_references.to_h { |reference| [ reference[:judge], reference[:eligible_pairs] ] }

      assert_equal({ users(:doug) => 1, users(:matt) => 2 }, counts)
    end

    it 'counts the queries whose whole top list each judge rated' do
      rate_queries_for_calibration(book, users(:matt), queries: 2, depth: 2)
      book.query_doc_pairs.find_by(doc_id: 'doc_1_1').judgements.find_by(user: users(:matt)).update!(judge_later: true)

      matt = book.calibration_references.find { |reference| reference[:judge] == users(:matt) }

      assert_equal 1, matt[:complete_queries]
    end

    it 'is empty when nobody has rated anything' do
      assert_empty book.calibration_references
    end
  end

  describe 'query_doc_pairs_within_rank_depth' do
    let(:book) { books(:james_bond_movies) }

    it 'returns all query_doc_pairs when rank_depth is nil' do
      assert_nil book.rank_depth
      assert_equal book.query_doc_pairs.to_a.sort, book.query_doc_pairs_within_rank_depth.to_a.sort
    end

    it 'excludes pairs ranked below rank_depth' do
      book.update!(rank_depth: 2)

      doc_ids = book.query_doc_pairs_within_rank_depth.pluck(:doc_id)

      assert_includes doc_ids, 'SeanConnery'   # position 1
      assert_includes doc_ids, 'DanielCraig'   # position 2
      assert_not_includes doc_ids, 'TimothyDalton' # position 3
      assert_not_includes doc_ids, 'GeorgeLazenby' # position 6
    end

    it 'excludes a nil-position pair even when rank_depth is set' do
      nil_position_pair = book.query_doc_pairs.create!(
        query_text:      'Nil Position Rank Depth Test',
        doc_id:          'NilPositionRankDepthDoc',
        position:        nil,
        document_fields: '{"title":"Test"}'
      )
      book.update!(rank_depth: 100)

      assert_not_includes book.query_doc_pairs_within_rank_depth, nil_position_pair
    ensure
      nil_position_pair&.destroy
    end
  end

  describe 'judgement merging' do
    let(:book) { books(:james_bond_movies) }

    it 'defaults to quepid_classic with no tiers' do
      assert_predicate Book.new, :judgement_merge_rule_quepid_classic?
      assert_nil Book.new.judgement_merge_tiers
    end

    it 'rejects an unknown rule' do
      book.judgement_merge_rule = 'telepathy'

      assert_not book.valid?
      assert book.errors.key?(:judgement_merge_rule)
    end

    it 'accepts tiers that name each judge kind at most once' do
      book.judgement_merge_tiers = %w[human ai]

      assert_predicate book, :valid?
    end

    it 'rejects unknown or repeated judge kinds in the tiers' do
      [ %w[human robot], %w[human human], 'human' ].each do |tiers|
        book.judgement_merge_tiers = tiers

        assert_not book.valid?, "#{tiers.inspect} should be invalid"
      end
    end

    it 'reads and writes tiers as a comma-separated list for the form' do
      book.judgement_merge_tier_list = 'human,ai'

      assert_equal %w[human ai], book.judgement_merge_tiers
      assert_equal 'human,ai', book.judgement_merge_tier_list

      book.judgement_merge_tier_list = ''

      assert_nil book.judgement_merge_tiers
    end

    it 'resyncs its cases when the rule or tiers change' do
      assert_enqueued_with(job: UpdateCaseJob, args: [ book ]) do
        book.update!(judgement_merge_rule: 'mean')
      end
      assert_enqueued_with(job: UpdateCaseJob, args: [ book ]) do
        book.update!(judgement_merge_tiers: %w[human])
      end
    end

    it 'does not resync its cases for other changes' do
      assert_no_enqueued_jobs(only: UpdateCaseJob) do
        book.update!(name: 'Renamed')
      end
    end
  end

  describe 'scoring guidelines' do
    test 'default_scoring_guidelines returns four-point guidelines for 4-point scale' do
      book = Book.new(scale: [ 0, 1, 2, 3 ])

      assert_equal Book::FOUR_POINT_GUIDELINES, book.default_scoring_guidelines
    end

    test 'default_scoring_guidelines returns two-point guidelines for 2-point scale' do
      book = Book.new(scale: [ 0, 1 ])

      assert_equal Book::TWO_POINT_GUIDELINES, book.default_scoring_guidelines
    end

    test 'default_scoring_guidelines returns four-point guidelines for other scales' do
      book = Book.new(scale: [ 0, 1, 2, 3, 4, 5 ])

      assert_equal Book::FOUR_POINT_GUIDELINES, book.default_scoring_guidelines
    end

    test 'effective_scoring_guidelines returns custom guidelines when set' do
      custom_guidelines = '# My Custom Guidelines'
      book = Book.new(scale: [ 0, 1, 2, 3 ], scoring_guidelines: custom_guidelines)

      assert_equal custom_guidelines, book.effective_scoring_guidelines
    end

    test 'effective_scoring_guidelines returns default guidelines when not set' do
      book = Book.new(scale: [ 0, 1, 2, 3 ])

      assert_equal Book::FOUR_POINT_GUIDELINES, book.effective_scoring_guidelines
    end

    test 'effective_scoring_guidelines returns default guidelines when blank' do
      book = Book.new(scale: [ 0, 1 ], scoring_guidelines: '   ')

      assert_equal Book::TWO_POINT_GUIDELINES, book.effective_scoring_guidelines
    end
  end

  describe 'judge_activity_rows' do
    let(:book) { books(:james_bond_movies) }

    it 'is empty for a book with no judgements and no assigned AI judges' do
      assert_empty books(:empty_book).judge_activity_rows
    end

    it 'includes a human judge once they have judged something' do
      book.query_doc_pairs.first.judgements.create!(user: users(:matt), rating: 1)

      row = book.judge_activity_rows.find { |r| r[:judge] == users(:matt) }

      assert_not_nil row
      assert_equal 1, row[:count]
    end

    it 'includes an assigned AI judge even with zero judgements' do
      star_wars_book = books(:book_of_star_wars_judgements)
      star_wars_book.ai_judges << users(:judge_judy)

      row = star_wars_book.judge_activity_rows.find { |r| r[:judge] == users(:judge_judy) }

      assert_not_nil row
      assert_equal 0, row[:count]
    end

    it 'sorts rows by judge full name' do
      book.query_doc_pairs.first.judgements.create!(user: users(:jane), rating: 1)
      book.query_doc_pairs.limit(2).last.judgements.create!(user: users(:doug), rating: 1)

      names = book.judge_activity_rows.map { |row| row[:judge].fullname }

      assert_equal names.sort, names
    end
  end

  describe 'query_doc_pairs_within_rank_depth' do
    let(:book) { books(:james_bond_movies) }

    it 'returns all query_doc_pairs when rank_depth is nil' do
      assert_nil book.rank_depth
      assert_equal book.query_doc_pairs.to_a.sort, book.query_doc_pairs_within_rank_depth.to_a.sort
    end

    it 'excludes pairs ranked below rank_depth' do
      book.update!(rank_depth: 2)

      doc_ids = book.query_doc_pairs_within_rank_depth.pluck(:doc_id)

      assert_includes doc_ids, 'SeanConnery'   # position 1
      assert_includes doc_ids, 'DanielCraig'   # position 2
      assert_not_includes doc_ids, 'TimothyDalton' # position 3
      assert_not_includes doc_ids, 'GeorgeLazenby' # position 6
    end

    it 'excludes a nil-position pair even when rank_depth is set' do
      nil_position_pair = book.query_doc_pairs.create!(
        query_text:      'Nil Position Rank Depth Test',
        doc_id:          'NilPositionRankDepthDoc',
        position:        nil,
        document_fields: '{"title":"Test"}'
      )
      book.update!(rank_depth: 100)

      assert_not_includes book.query_doc_pairs_within_rank_depth, nil_position_pair
    ensure
      nil_position_pair&.destroy
    end
  end
end
