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
require 'test_helper'

class JudgementTest < ActiveSupport::TestCase
  describe 'uniqueness of judgements' do
    let(:query_doc_pair) { query_doc_pairs(:one) }
    let(:user) { users(:random) }
    let(:user2) { users(:doug) }

    test 'Prevent saving two judgements from the same user' do
      judgement = Judgement.create(user: user, query_doc_pair: query_doc_pair, rating: 4.4)
      assert judgement.save

      duplicate_judgement = Judgement.create(user: user, query_doc_pair: query_doc_pair, rating: 1.0)
      assert_not duplicate_judgement.save
      assert_includes duplicate_judgement.errors, :user_id

      judgement2 = Judgement.create(user: user2, query_doc_pair: query_doc_pair, rating: 1.0)
      assert judgement2.save
    end

    test 'However multiple anonymous judgements is okay' do
      judgement = Judgement.create(user: nil, query_doc_pair: query_doc_pair, rating: 4.4)
      assert judgement.save

      duplicate_judgement = Judgement.create(user: nil, query_doc_pair: query_doc_pair, rating: 1.0)
      assert duplicate_judgement.save
      assert_not duplicate_judgement.errors.include?(:user_id)
    end
  end
  describe 'unrateable attribute behavior' do
    let(:query_doc_pair) { query_doc_pairs(:one) }

    test 'Saving a judgement marks unrateable as false' do
      judgement = Judgement.create(query_doc_pair: query_doc_pair, rating: 4.4)
      assert_not judgement.unrateable
    end

    test "a judgement with no rating that isn't marked unrateable fails" do
      judgement = Judgement.create(query_doc_pair: query_doc_pair)
      assert_not judgement.unrateable
      assert_not judgement.valid?
      assert_includes judgement.errors, :rating
    end

    test 'mark a judgement with no ratings as unratable works' do
      judgement = Judgement.create(query_doc_pair: query_doc_pair)
      judgement.mark_unrateable!
      assert judgement.unrateable

      assert_predicate judgement, :valid?
    end

    test 'mark a judgement with ratings as unrateble clears exiting rating' do
      judgement = Judgement.create(query_doc_pair: query_doc_pair, rating: 4.4)
      judgement.mark_unrateable!
      assert_nil judgement.rating
    end

    test 'set a rating on a judgement that was marked unrateable, flips it to rateable' do
      judgement = Judgement.create(query_doc_pair: query_doc_pair)
      judgement.mark_unrateable!
      assert judgement.unrateable
      judgement.rating = 4
      assert_not judgement.unrateable
      assert_predicate judgement, :valid?
    end
  end

  describe 'judge_later attribute behavior' do
    let(:query_doc_pair) { query_doc_pairs(:one) }

    test 'Saving a judgement marks unrateable as false' do
      judgement = Judgement.create(query_doc_pair: query_doc_pair, rating: 4.4)
      assert_not judgement.judge_later
    end

    test "a judgement with no rating that isn't marked judge_later fails" do
      judgement = Judgement.create(query_doc_pair: query_doc_pair)
      assert_not judgement.judge_later
      assert_not judgement.valid?
      assert_includes judgement.errors, :rating
    end

    test 'mark a judgement with no ratings as judge_later works' do
      judgement = Judgement.create(query_doc_pair: query_doc_pair)
      judgement.mark_judge_later!
      assert judgement.judge_later

      assert_predicate judgement, :valid?
    end

    test 'mark a judgement with ratings as judge_later clears exiting rating' do
      judgement = Judgement.create(query_doc_pair: query_doc_pair, rating: 4.4)
      judgement.mark_judge_later!
      assert_nil judgement.rating
    end

    test 'set a rating on a judgement that was marked judge_later, flips it to rateable' do
      judgement = Judgement.create(query_doc_pair: query_doc_pair)
      judgement.mark_judge_later!
      assert judgement.judge_later
      judgement.rating = 4
      assert_not judgement.judge_later
      assert_predicate judgement, :valid?
    end
  end

  describe 'unrateable_reason' do
    let(:pair) { query_doc_pairs(:jbm_qdp1) }
    let(:ai) { AiJudge.create!(name: 'Robo') }

    def reason_for explanation, user: ai, unrateable: true
      Judgement.new(query_doc_pair: pair, user: user, unrateable: unrateable, explanation: explanation).unrateable_reason
    end

    it 'names the confidence floor, with both numbers' do
      assert_equal 'its confidence (0.2) was below its minimum confidence of 0.5',
                   reason_for("Jev rated 0. [confidence 0.2 is below this judge's minimum confidence of 0.5, so it was marked unrateable]")
    end

    it 'names an off-scale rating, a failed call, and a missing rating' do
      assert_equal "its rating wasn't one of the book's scale values", reason_for('Good. [LLM returned rating 2.0, outside the scale [0, 1]]')
      assert_equal 'the call to the model failed', reason_for('BOOM: API request failed: timeout')
      assert_equal 'it gave no rating', reason_for(nil)
    end

    it 'recognizes an off-scale rating annotated by JudgementFinalizer' do
      judgement = Judgement.new(query_doc_pair: pair, user: ai, rating: 3.0, explanation: 'Good.')
      JudgementFinalizer.call(judgement, scale: JudgeScale.new([ 0, 1 ]))

      assert_equal "its rating wasn't one of the book's scale values", judgement.unrateable_reason
    end

    it 'reports a missing rating when the explanation only mentions the scale' do
      explanations = [
        "Cannot rate a document outside this book's scale.",
        'This document falls outside the scale.',
        "Example: [LLM returned rating 3.0, outside this book's scale [0, 1]]. No rating given.",
        "[LLM returned rating N/A, outside this book's scale [0, 1]]"
      ]
      explanations.each do |explanation|
        judgement = Judgement.new(query_doc_pair: pair, user: ai, rating: nil, explanation: explanation)
        JudgementFinalizer.call(judgement, scale: JudgeScale.new([ 0, 1 ]))

        assert_equal 'it gave no rating', judgement.unrateable_reason, explanation
      end
    end

    it 'gives an escalated judgement its own reason, not the one it quotes from the judge before it' do
      source = pair.judgements.create!(user: ai, unrateable: true)
      escalated = Judgement.new(query_doc_pair: pair, user: AiJudge.create!(name: 'Backup'), rating: 2.0,
                                escalated_from_judgement: source, explanation: 'Mostly relevant.')
      JudgementFinalizer.call(escalated, scale: JudgeScale.new([ 0, 1 ]))
      escalated.explanation = 'Escalated from Robo, whose answer was unrateable: Jev rated 1. [confidence 0.73 is ' \
                              "below this judge's minimum confidence of 0.8, so it was marked unrateable]\n\n" \
                              "#{escalated.explanation}"

      assert_equal "its rating wasn't one of the book's scale values", escalated.unrateable_reason
    end

    it 'reads past the escalation note once the judgement it answered has been deleted' do
      source = pair.judgements.create!(user: ai, unrateable: true, explanation: 'Not enough context.')
      escalated = pair.judgements.create!(user: AiJudge.create!(name: 'Backup'), unrateable: true, escalated_from_judgement: source,
                                          explanation: "Escalated from Robo, whose answer was unrateable: Not enough context.\n\n" \
                                                       'BOOM: API request failed: 500')
      Judgement.where(id: source.id).delete_all

      assert_nil escalated.reload.escalated_from_judgement_id
      assert_equal 'the call to the model failed', escalated.unrateable_reason
    end

    it 'says nothing for a rateable judgement or a person' do
      assert_nil reason_for('fine', unrateable: false)
      assert_nil reason_for('no idea', user: users(:matt))
    end
  end

  describe 'confidence' do
    let(:query_doc_pair) { query_doc_pairs(:one) }

    def judged rating:, confidence:
      Judgement.create!(user: users(:random), query_doc_pair: query_doc_pair, rating: rating, confidence: confidence)
    end

    test 'is optional, and must be between 0 and 1 when given' do
      assert_predicate Judgement.new(query_doc_pair: query_doc_pair, rating: 1), :valid?
      [ 0, 0.5, 1 ].each { |c| assert_predicate Judgement.new(query_doc_pair: query_doc_pair, rating: 1, confidence: c), :valid? }
      [ -0.1, 1.1, 'sure' ].each { |c| assert_not_predicate Judgement.new(query_doc_pair: query_doc_pair, rating: 1, confidence: c), :valid? }
    end

    test 'a new rating saved without a confidence drops the old one' do
      judgement = judged(rating: 1, confidence: 0.4)
      judgement.update!(rating: 3)

      assert_nil judgement.reload.confidence
    end

    test 'a re-run that repeats both rating and confidence keeps it' do
      judgement = judged(rating: 1, confidence: 0.4)
      judgement.update!(rating: 2, confidence: 0.4)

      assert_in_delta 0.4, judgement.reload.confidence
    end

    test 'saving without touching the rating keeps it' do
      judgement = judged(rating: 1, confidence: 0.4)
      judgement.update!(explanation: 'edited')

      assert_in_delta 0.4, judgement.reload.confidence
    end

    test 'an unrateable judgement keeps the confidence it was rejected for' do
      judgement = judged(rating: 1, confidence: 0.2)
      judgement.mark_unrateable!

      assert_in_delta 0.2, judgement.reload.confidence
    end

    test 'a failed save does not leak confidence tracking into a later save on the same object' do
      judgement = judged(rating: 1, confidence: 0.4)
      other = Judgement.create!(user: users(:doug), query_doc_pair: query_doc_pair, rating: 1)

      # This attempt assigns a confidence but fails for an unrelated reason (a duplicate
      # user_id on this pair), so it never reaches the point where confidence tracking would
      # normally reset.
      judgement.user_id = other.user_id
      judgement.rating = 2
      judgement.confidence = 0.4
      assert_not judgement.save

      # A later, unrelated save on this same object must still apply the "rating changed
      # without a confidence" rule -- it must not still think a confidence was just assigned
      # because of the earlier failed attempt.
      judgement.user_id = users(:random).id
      judgement.rating = 3
      assert judgement.save

      assert_nil judgement.reload.confidence
    end
  end
end
