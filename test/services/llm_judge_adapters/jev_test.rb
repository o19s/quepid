# frozen_string_literal: true

require 'test_helper'

module LlmJudgeAdapters
  class JevTest < ActiveSupport::TestCase
    let(:judge) { users(:judge_judy) }
    let(:book) { books(:james_bond_movies) } # scale 0,1 labelled Not Relevant / Relevant
    let(:query_doc_pair) { query_doc_pairs(:starwars_qdp1) }
    let(:judgement) { Judgement.new(query_doc_pair: query_doc_pair, user: judge) }
    let(:adapter) { Jev.new({ llm_provider: 'typesafe_jev', llm_model: 'jev-latest' }) }

    def envelope system_prompt: 'Judge relevance.', scale: JudgeScale::NONE
      adapter.request_envelope(query_doc_pair, system_prompt: system_prompt, scale: scale)
    end

    def score_answer score:, confidence: 0.9, probabilities: { '0' => 0.1, '1' => 0.9 }
      {
        'model'   => 'jev-1.13.0',
        'answers' => {
          'relevance' => {
            'type'          => 'score', 'score' => score, 'confidence' => confidence,
            'probabilities' => probabilities,
            'legend'        => { '0' => 'Not Relevant', '1' => 'Relevant' }
          },
        },
      }
    end

    describe 'the request' do
      test 'asks one score question against the book scale, at the systemone endpoint' do
        result = envelope(scale: JudgeScale.for(book))

        assert_equal 'v1/systemone', result[:path]
        assert_empty result[:headers] # the connection authenticates
        assert_equal 'jev-latest', result[:body][:model]

        question = result[:body][:questions]['relevance']

        assert_equal 'score', question[:type]
        assert_equal [ 'Not Relevant', 'Relevant' ], question[:criteria]
        assert_equal 'Judge relevance.', question[:instructions]
      end

      test 'sends the pair as a text state object, never as a chat prompt' do
        state = envelope(scale: JudgeScale.for(book))[:body][:state]

        assert_equal query_doc_pair.query_text, state[:query]
        assert_equal query_doc_pair.document_fields.keys.sort, state[:document].keys.sort
        assert_not state.to_json.include?('image_url'), 'Jev takes text only; no chat image block'
      end

      test 'appends the book scoring guidelines to the instructions when it has them' do
        book.update!(scoring_guidelines: 'Prefer exact title matches.')

        assert_includes envelope(scale: JudgeScale.for(book))[:body][:questions]['relevance'][:instructions],
                        'Prefer exact title matches.'
      end

      test 'a scale longer than ten levels is asked as a choice between the rating values' do
        long_scale = Book.new(name: 'Long', scale: (0..12).to_a)
        question = envelope(scale: JudgeScale.for(long_scale))[:body][:questions]['relevance']

        assert_equal 'choice', question[:type]
        assert_equal 13, question[:criteria].size
        assert_equal "Rating 7 on this book's scale", question[:criteria]['7']
      end

      test 'a book with no scale is refused, because there is nothing to rate against' do
        error = assert_raises(RuntimeError) { envelope(scale: JudgeScale.for(Book.new(name: 'Scaleless', scale: []))) }

        assert_equal Jev::NO_SCALE_MESSAGE, error.message
      end

      test 'a request with no scale at all says where to get one' do
        from_prompts = assert_raises(RuntimeError) { adapter.envelope([], 'Judge relevance.') }
        from_pair = assert_raises(RuntimeError) { envelope }

        assert_match(/run it from a book/, from_prompts.message)
        assert_match(/run it from a book/, from_pair.message)
      end

      def state_for document_fields
        query_doc_pair.document_fields = document_fields
        envelope(scale: JudgeScale.for(book))[:body][:state]
      end

      def fields name, count, value
        (1..count).to_h { |i| [ "#{name}_#{i}", value ] }
      end

      # As close to the limit as cutting every long field by the same amount gets.
      def assert_fills_state state
        assert_includes (Jev::MAX_STATE_CHARS - 100)..Jev::MAX_STATE_CHARS, state.to_json.length
      end

      test 'a state over the limit is cut to it by shortening only the long fields' do
        state = state_for(fields('body', 21, 'x' * 4_000).merge(fields('meta', 5, 'red')))

        assert_fills_state state
        assert_equal 1, state[:document].values_at(*fields('body', 21, nil).keys).uniq.size
        assert state[:document]['body_1'].end_with?(Jev::TRUNCATION_MARKER)
        assert_equal fields('meta', 5, 'red'), state[:document].slice(*fields('meta', 5, nil).keys)
      end

      test 'a state over the limit is cut to it when no field is over the field limit' do
        assert_fills_state state_for(fields('body', 25, 'x' * 3_500).merge(fields('meta', 25, 'red')))
      end

      test 'text that JSON escaping doubles is not cut by more than the limit asks' do
        state = state_for(fields('body', 20, '"' * 4_000).merge('id' => 'SKU-1'))

        assert_fills_state state
        assert_equal 'SKU-1', state[:document]['id']
      end

      test 'a state under the limit keeps its fields whole' do
        document = fields('body', 19, 'x' * 4_000)

        assert_equal document, state_for(document)[:document]
      end

      test 'a value is never cut to something longer than itself' do
        document = fields('meta', 5_000, 'red')

        assert_operator document.to_json.length, :>, Jev::MAX_STATE_CHARS
        assert_equal document, state_for(document)[:document]
      end

      test 'a state the document cannot bring under the limit still shortens the document' do
        query_doc_pair.information_need = 'x' * Jev::MAX_STATE_CHARS

        assert_equal({ 'body' => Jev::TRUNCATION_MARKER, 'id' => 'SKU-1' }, state_for({ 'body' => 'x' * 4_000, 'id' => 'SKU-1' })[:document])
        assert_empty state_for({})[:document]
      end

      test 'an oversized document field is capped rather than left to 422' do
        query_doc_pair.document_fields = { 'body' => 'x' * 9_000 }
        state = envelope(scale: JudgeScale.for(book))[:body][:state]

        assert_operator state[:document]['body'].length, :<=, Jev::MAX_FIELD_CHARS + 20
        assert_includes state[:document]['body'], Jev::TRUNCATION_MARKER.strip
      end

      test 'a pair with no document fields sends an empty document' do
        # Test & Refine posts the fields form as typed, so an untouched one arrives as "".
        query_doc_pair.document_fields = ''
        state = envelope(scale: JudgeScale.for(book))[:body][:state]

        assert_equal({}, state[:document])
      end

      test 'the envelope is still inert data that survives JSON' do
        result = envelope(scale: JudgeScale.for(book))

        assert_equal result.deep_stringify_keys, JSON.parse(result.to_json)
      end
    end

    describe 'reading the answer' do
      test 'snaps the score onto one of the book own rating values' do
        adapter.apply_response(judgement, score_answer(score: 0.8), scale: JudgeScale.for(book))

        assert_in_delta(1.0, judgement.rating)
      end

      test 'rounds down below the midpoint as well' do
        adapter.apply_response(judgement, score_answer(score: 0.4), scale: JudgeScale.for(book))

        assert_in_delta(0.0, judgement.rating)
      end

      test 'a malformed score does not become the lowest rating' do
        adapter.apply_response(judgement, score_answer(score: 'not a score'), scale: JudgeScale.for(book))

        assert_nil judgement.rating
      end

      test 'a scale that does not start at zero maps by level, not by value' do
        four_point = Book.new(name: 'Four', scale: [ 1, 2, 3, 4 ])
        answer = score_answer(score: 0.0, probabilities: { '0' => 1.0 })

        adapter.apply_response(judgement, answer, scale: JudgeScale.for(four_point))

        assert_in_delta(1.0, judgement.rating)
      end

      test 'writes an explanation out of the numbers, since Jev writes no prose' do
        answer = score_answer(score: 0.57, confidence: 0.35, probabilities: { '0' => 0.43, '1' => 0.57 })

        adapter.apply_response(judgement, answer, scale: JudgeScale.for(book))

        assert_equal 'Jev rated 1 ("Relevant") -- raw score 0.57 of 0-1, confidence 0.35. ' \
                     'Distribution: 0: 43%, 1: 57%. (model jev-1.13.0)',
                     judgement.explanation
      end

      test 'a choice answer is the rating itself' do
        answer = {
          'model'   => 'jev-1.13.0',
          'answers' => { 'relevance' => { 'type'          => 'choice', 'choice' => '7', 'confidence' => 0.8,
                                          'probabilities' => { '7' => 0.8, '2' => 0.2 } } },
        }

        adapter.apply_response(judgement, answer, scale: JudgeScale.for(Book.new(name: 'Long', scale: (0..12).to_a)))

        assert_in_delta(7.0, judgement.rating)
        assert_includes judgement.explanation, 'Jev rated 7'
      end

      test 'a malformed or off-scale choice does not become the lowest rating' do
        [ 'not a choice', '99' ].each do |choice|
          answer = {
            'answers' => { 'relevance' => { 'type' => 'choice', 'choice' => choice, 'confidence' => 0.8 } },
          }

          adapter.apply_response(judgement, answer, scale: JudgeScale.for(Book.new(name: 'Long', scale: (0..12).to_a)))

          assert_nil judgement.rating, "expected #{choice.inspect} to be rejected"
        end
      end

      test 'a missing answer is an error the caller can turn into an unrateable judgement' do
        assert_raises(RuntimeError) { adapter.apply_response(judgement, { 'answers' => {} }, scale: JudgeScale.for(book)) }
      end

      test 'applying a response saves nothing' do
        adapter.apply_response(judgement, score_answer(score: 1.0), scale: JudgeScale.for(book))

        assert_predicate judgement, :new_record?
      end
    end

    describe 'storing the confidence' do
      test 'keeps the reported confidence on the judgement' do
        adapter.apply_response(judgement, score_answer(score: 0.57, confidence: 0.35), scale: JudgeScale.for(book))

        assert_in_delta 0.35, judgement.confidence
      end

      test 'a missing confidence is stored as none, not as 0' do
        adapter.apply_response(judgement, score_answer(score: 1.0, confidence: nil), scale: JudgeScale.for(book))

        assert_nil judgement.confidence
        assert_in_delta(1.0, judgement.rating)
      end

      test 'an out-of-range or malformed confidence is not stored, but the rating is kept' do
        [ 1.7, -0.1, 'very' ].each do |bad|
          fresh = Judgement.new(query_doc_pair: query_doc_pair, user: judge)
          adapter.apply_response(fresh, score_answer(score: 1.0, confidence: bad), scale: JudgeScale.for(book))

          assert_nil fresh.confidence
          assert_in_delta(1.0, fresh.rating)
          assert_includes fresh.explanation, 'is not between 0 and 1, so it was not stored'
        end
      end
    end

    describe 'the confidence floor' do
      let(:picky) { Jev.new({ llm_provider: 'typesafe_jev', jev_min_confidence: 0.5 }) }

      test 'a spread out answer is treated as no answer, with the numbers kept for review' do
        answer = score_answer(score: 0.5, confidence: 0.2, probabilities: { '0' => 0.5, '1' => 0.5 })

        picky.apply_response(judgement, answer, scale: JudgeScale.for(book))

        assert_predicate judgement, :unrateable
        assert_nil judgement.rating
        assert_in_delta 0.2, judgement.confidence, 0.001, 'the rejected confidence is what the threshold is chosen from'
        assert_includes judgement.explanation, 'confidence 0.2'
        assert_includes judgement.explanation,
                        "[confidence 0.2 is below this judge's minimum confidence of 0.5, so it was marked unrateable]"
      end

      test 'a confident answer passes the floor' do
        picky.apply_response(judgement, score_answer(score: 1.0, confidence: 0.95), scale: JudgeScale.for(book))

        assert_in_delta(1.0, judgement.rating)
        assert_not judgement.unrateable
        assert_not_includes judgement.explanation, 'minimum confidence'
      end

      test 'an over-range confidence clears the floor even though it is not stored' do
        picky.apply_response(judgement, score_answer(score: 1.0, confidence: 1.7), scale: JudgeScale.for(book))

        assert_not judgement.unrateable
        assert_nil judgement.confidence
      end

      test 'a missing confidence is still below the floor' do
        picky.apply_response(judgement, score_answer(score: 1.0, confidence: nil), scale: JudgeScale.for(book))

        assert_predicate judgement, :unrateable
        assert_nil judgement.confidence
      end

      test 'with no floor configured every answer counts' do
        adapter.apply_response(judgement, score_answer(score: 1.0, confidence: 0.01), scale: JudgeScale.for(book))

        assert_in_delta(1.0, judgement.rating)
        assert_not judgement.unrateable
      end
    end

    describe 'document images (ADR 0009)' do
      let(:image_url) { 'http://198.51.100.10/product.png' }
      let(:pair) { QueryDocPair.new(query_text: 'red shoe', document_fields: { 'title' => 'Red shoe', 'image' => image_url }) }
      let(:imaging) { Jev.new({ llm_provider: 'typesafe_jev', llm_include_images: 'true' }) }

      def serve width, height
        stub_request(:get, image_url).to_return(body: Vips::Image.black(width, height).write_to_buffer('.png'))
      end

      def request_for adapter = imaging, query_doc_pair = pair
        adapter.request_envelope(query_doc_pair, system_prompt: 'Judge relevance.', scale: JudgeScale.for(book))
      end

      test 'sends no image and no header while images are off, as they are by default' do
        result = request_for(adapter)
        adapter.apply_response(judgement, score_answer(score: 1), scale: JudgeScale.for(book))

        assert_not_includes judgement.explanation, 'document image'

        assert_nil result[:body][:assets]
        assert_nil result[:headers]['TypeSafe-Danger-Zone-Images']
      end

      test 'attaches the image as an asset referenced from the state, with the images header' do
        serve 600, 400

        result = request_for
        reference = result[:body][:state][:image]
        asset = result[:body][:assets].fetch(reference)

        assert_match(/\Aquepid-image-\h{16}\z/, reference)
        assert_equal 1, result[:body].except(:assets).to_json.scan(reference).size
        assert_equal 'true', result[:headers]['TypeSafe-Danger-Zone-Images']
        assert_nil result[:headers]['Authorization'] # the connection authenticates
        assert_equal 'image', asset[:type]
        assert_equal 'jpg', asset[:format]
        image = Vips::Image.new_from_buffer(asset[:data_base64].unpack1('m0'), '')
        assert_equal [ 450, 300 ], [ image.width, image.height ], 'resized to the recommended 300 px'
        assert_equal image_url, result[:body][:state][:document]['image'], 'the URL text stays in the document'
      end

      test 'resizes to the judge size when it has one, and to the recommended size when it is out of range' do
        serve 600, 400
        { '400' => 400, '9999' => 300 }.each do |size, shorter|
          adapter = Jev.new({ llm_provider: 'typesafe_jev', llm_include_images: 'true', llm_image_dimensions: size })
          asset = request_for(adapter)[:body][:assets].values.first

          assert_equal shorter, Vips::Image.new_from_buffer(asset[:data_base64].unpack1('m0'), '').height, size
        end
      end

      test 'an image it cannot use is left out, and the explanation says why' do
        stub_request(:get, image_url).to_return(status: 404)

        result = request_for

        assert_nil result[:body][:assets]
        assert_nil result[:body][:state][:image]
        assert_nil result[:headers]['TypeSafe-Danger-Zone-Images']

        imaging.apply_response(judgement, score_answer(score: 1), scale: JudgeScale.for(book))

        assert_in_delta 1.0, judgement.rating
        assert judgement.explanation.end_with?('[document image not sent: the image download returned HTTP 404; judged on text only]')
      end

      test 'one pair note never lands on the next' do
        stub_request(:get, image_url).to_return(status: 404)
        request_for
        serve 600, 400
        request_for

        imaging.apply_response(judgement, score_answer(score: 1), scale: JudgeScale.for(book))

        assert_not_includes judgement.explanation, 'document image not sent'
        assert judgement.explanation.end_with?('[with document image, 450×300]')
      end

      test 'a missing scale fails before anything is downloaded' do
        assert_raises(RuntimeError) { imaging.request_envelope(pair, system_prompt: 'x', scale: JudgeScale::NONE) }
        assert_not_requested :get, image_url
      end
    end
  end
end
