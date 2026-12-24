# frozen_string_literal: true

require 'test_helper'

module Api
  module V1
    module Import
      class RatingsControllerTest < ActionController::TestCase
        let(:user)  { users(:random) }
        let(:acase) { cases(:import_ratings_case) }
        let(:query) { queries(:import_ratings_query) }

        before do
          @controller = Api::V1::Import::RatingsController.new

          login_user user
        end

        def with_import_error error
          original = RatingsImporter.instance_method(:import)
          RatingsImporter.define_method(:import) { raise error }
          yield
        ensure
          RatingsImporter.define_method(:import, original)
        end

        describe '#create' do
          test 'reports unexpected import errors without exposing details' do
            error = RuntimeError.new('secret database details')
            reported = []
            subscriber = Object.new
            subscriber.define_singleton_method(:report) { |exception, **| reported << exception }
            Rails.error.subscribe(subscriber)
            with_import_error(error) do
              post :create, params: { case_id: acase.id, ratings: [] }
            end
            assert_includes reported, error

            assert_response :bad_request
            assert_equal({ 'message' => 'Unable to import ratings. Please try again.' }, response.parsed_body)
          ensure
            Rails.error.unsubscribe(subscriber)
          end

          test 'does not swallow process-level exceptions' do
            [ Interrupt, NoMemoryError, SystemExit ].each do |error_class|
              with_import_error(error_class.new('stop')) do
                assert_raises(error_class) do
                  post :create, params: { case_id: acase.id, ratings: [] }
                end
              end
            end
          end

          test 'returns bad request for malformed LTR lines' do
            [ '3', '3 qid:1', '3 qid:1 # 1370' ].each do |line|
              assert_no_difference 'Rating.count' do
                post :create, params: { case_id: acase.id, file_format: 'ltr', ltr_text: line }
              end

              assert_response :bad_request
              assert_includes response.parsed_body['message'], 'Unable to import ratings'
              assert_includes response.parsed_body['message'], line
            end
          end

          test 'creates new queries when needed' do
            data = {
              case_id: acase.id,
              ratings: [
                { query_text: 'dog', doc_id: '123', rating: 1 },
                { query_text: 'dog', doc_id: '234', rating: 2 },
                { query_text: 'dog', doc_id: '456', rating: 3 }
              ],
            }
            assert_difference 'acase.queries.count' do
              post :create, params: data

              assert_response :ok
            end
          end

          test 'does not create new queries when already present' do
            data = {
              case_id: acase.id,
              ratings: [
                { query_text: query.query_text, doc_id: '123', rating: 1 },
                { query_text: query.query_text, doc_id: '234', rating: 2 },
                { query_text: query.query_text, doc_id: '456', rating: 3 }
              ],
            }
            assert_no_difference 'acase.queries.count' do
              post :create, params: data

              assert_response :ok
            end
          end

          test 'creates new ratings when needed' do
            data = {
              case_id: acase.id,
              ratings: [
                { query_text: 'dog', doc_id: '123', rating: 1 },
                { query_text: 'dog', doc_id: '234', rating: 2 },
                { query_text: 'dog', doc_id: '456', rating: 3 }
              ],
            }
            assert_difference 'Rating.count', 3 do
              post :create, params: data

              assert_response :ok
            end
          end

          test 'updates existing ratings' do
            data = {
              case_id: acase.id,
              ratings: [
                { query_text: query.query_text, doc_id: '123', rating: 1 },
                { query_text: query.query_text, doc_id: '234', rating: 2 },
                { query_text: query.query_text, doc_id: '456', rating: 3 }
              ],
            }

            rating = Rating.where(query_id: query.id, doc_id: '123').first

            assert_not_equal rating.rating, 1

            assert_no_difference 'Rating.count' do
              post :create, params: data

              assert_response :ok

              rating.reload

              assert_equal 1, rating.rating
            end
          end

          test 'clears existing ratings if flag is set to true' do
            data = {
              case_id:       acase.id,
              clear_queries: true,
              ratings:       [
                { query_text: query.query_text, doc_id: '123', rating: 1 },
                { query_text: query.query_text, doc_id: '234', rating: 2 }
              ],
            }

            assert_difference 'Rating.count', -1 do
              post :create, params: data

              assert_response :ok
            end
          end

          test 'deletes unused queries if flag is set to true' do
            data = {
              case_id:       acase.id,
              clear_queries: true,
              ratings:       [
                { query_text: 'dog', doc_id: '123', rating: 1 },
                { query_text: 'dog', doc_id: '234', rating: 2 },
                { query_text: 'dog', doc_id: '456', rating: 3 }
              ],
            }
            assert_not query.destroyed?
            assert_no_difference 'acase.queries.count' do
              post :create, params: data

              assert_response :ok
            end
            assert_not Query.exists?(query.id)
          end
        end
        describe '#create from RRE' do
          test 'preserves queries without relevant documents but omits empty document groups' do
            rre = { queries: [
              { placeholders: { '$query' => 'no documents' } },
              { placeholders: { '$query' => 'empty groups' }, relevant_documents: {} }
            ] }

            post :create, params: { case_id: acase.id, file_format: 'rre', rre_json: rre.to_json }

            assert_response :ok
            assert_empty acase.queries.find_by!(query_text: 'no documents').ratings
            assert_not acase.queries.exists?(query_text: 'empty groups')
          end

          test 'returns bad request when the RRE file is not valid JSON' do
            # truncated, HTML, empty and missing
            [ '{', '<html></html>', '', nil ].each do |rre_json|
              assert_no_difference 'Rating.count' do
                post :create, params: { case_id: acase.id, file_format: 'rre', rre_json: rre_json }.compact
              end

              assert_response :bad_request
              assert_equal 'Unable to import ratings. RRE file is not valid JSON', response.parsed_body['message']
            end
          end

          test 'returns bad request when RRE JSON has no queries array' do
            [ '{}', '{"queries":null}', '{"queries":{}}', '[]', 'null', '[null]' ].each do |rre_json|
              assert_no_difference 'Rating.count' do
                post :create, params: { case_id: acase.id, file_format: 'rre', rre_json: rre_json }
              end

              assert_response :bad_request
              assert_includes response.parsed_body['message'], 'Unable to import ratings'
              assert_includes response.parsed_body['message'], 'no queries'
            end
          end

          test 'accepts an RRE file whose queries array is empty' do
            assert_no_difference 'Rating.count' do
              post :create, params: { case_id: acase.id, file_format: 'rre', rre_json: '{"queries":[]}' }
            end

            assert_response :ok
            assert_equal({ 'message' => 'Success!' }, response.parsed_body)
          end

          test 'returns bad request when an RRE query is not a ratings entry' do
            # A null element, a Quepid ratings export, and a document group that is not an array of ids.
            payloads = [
              [ '{"queries":[{}]}', 'no $query placeholder' ],
              [ '{"queries":[null]}', 'not an object' ],
              [ '{"queries":[{"query":"star trek","ratings":{"193":1}}]}', 'no $query placeholder' ],
              [ '{"queries":[{"placeholders":{"$query":"q"},"relevant_documents":{"1":"x"}}]}', 'not arrays' ],
              [ '{"queries":[{"placeholders":["$query"]}]}', 'no $query placeholder' ],
              [ '{"queries":[{"placeholders":{"$query":"q"},"relevant_documents":[1]}]}', 'not arrays' ],
              [ '{"queries":[{"placeholders":{"$query":"q"},"relevant_documents":{"193":{"score":1}}}]}', 'not arrays' ],
              [ '{"queries":[{"placeholders":{"$query":"q"},"relevant_documents":{"193":{"gain":null}}}]}', 'not arrays' ],
              [ '{"queries":[{"placeholders":{"$query":"q"},"relevant_documents":{"193":{"gain":1},"1":"x"}}]}', 'not arrays' ],
              [ '{"topics":{"name":"t"}}', 'topics is not an array' ],
              [ '{"topics":[{"query_groups":"g"}]}', 'query_groups is not an array' ],
              [ '{"topics":[{"query_groups":[{"name":"g"}]}]}', 'no queries' ]
            ]

            payloads.each do |rre_json, detail|
              assert_no_difference 'Rating.count' do
                post :create, params: { case_id: acase.id, file_format: 'rre', rre_json: rre_json }
              end

              assert_response :bad_request
              message = response.parsed_body['message']
              assert_includes message, 'Unable to import ratings'
              assert_includes message, detail
              assert_not_includes message, 'Please try again'
            end
          end

          test 'creates new queries from rre format mapped to hash format' do
            mock_rre_json = File.read('./test/controllers/api/v1/import/mock_rre_json.json')
            data = {
              case_id:       acase.id,
              clear_queries: true,
              rre_json:      mock_rre_json,
              file_format:   'rre',
            }

            assert_difference 'acase.queries.count' do
              post :create, params: data
              assert_response :ok
            end
          end

          test 'imports the doc id => gain shape that RRE uses and Quepid exports' do
            rre = { queries: [
              { placeholders:       { '$query' => 'star trek' },
                relevant_documents: { '193' => { gain: 1 }, '157' => { gain: 3 }, '152' => { rating: 2 } } }
            ] }

            post :create, params: { case_id: acase.id, file_format: 'rre', rre_json: rre.to_json }

            assert_response :ok
            ratings = acase.queries.find_by!(query_text: 'star trek').ratings
            assert_equal({ '193' => 1, '157' => 3, '152' => 2 }, ratings.to_h { |r| [ r.doc_id, r.rating ] })
          end

          test 'imports a nested RRE ratings file with group level judgements' do
            rre_json = File.read('./test/controllers/api/v1/import/mock_rre_nested_json.json')

            post :create, params: { case_id: acase.id, file_format: 'rre', rre_json: rre_json }

            assert_response :ok
            imported = acase.queries.reload.to_h do |q|
              [ q.query_text, q.ratings.to_h { |r| [ r.doc_id, r.rating ] } ]
            end
            # 'fender' inherits the group's judgements; 'Fender bass' overrides them.
            assert_equal({ '1' => 3, '2' => 1 }, imported['fender'])
            assert_equal({ '3' => 2 }, imported['Fender bass'])
            assert_equal({ '1' => 3 }, imported['jazz'])
          end

          test 'honors a custom query_placeholder' do
            rre = { query_placeholder: '$q', queries: [
              { placeholders: { '$q' => 'custom' }, relevant_documents: { '7' => { gain: 2 } } }
            ] }

            post :create, params: { case_id: acase.id, file_format: 'rre', rre_json: rre.to_json }

            assert_response :ok
            assert_equal 2, acase.queries.find_by!(query_text: 'custom').ratings.find_by!(doc_id: '7').rating
          end
        end

        describe '#create from LTR' do
          test 'imports LTR lines through the action including zero ratings' do
            post :create, params: {
              case_id:     acase.id,
              file_format: 'ltr',
              ltr_text:    "0 qid:2 # 9755 star trek\n\n3 qid:2 # 9756 star trek",
            }

            assert_response :ok
            imported_query = acase.queries.find_by!(query_text: 'star trek')
            assert_equal 0, imported_query.ratings.find_by!(doc_id: '9755').rating
            assert_equal 3, imported_query.ratings.find_by!(doc_id: '9756').rating
            assert_equal({ 'message' => 'Success!' }, response.parsed_body)
          end

          test 'convert a ltr line into a rating' do
            rating = @controller.rating_from_ltr_line('0    qid:2 #    9755 "star trek"')
            assert_equal '0', rating[:rating]
            assert_equal '9755', rating[:doc_id]
            assert_equal '"star trek"', rating[:query_text]

            rating = @controller.rating_from_ltr_line(' 0    qid:2 #    9755 star trek')
            assert_equal '0', rating[:rating]
            assert_equal '9755', rating[:doc_id]
            assert_equal 'star trek', rating[:query_text]
          end
        end
      end
    end
  end
end
