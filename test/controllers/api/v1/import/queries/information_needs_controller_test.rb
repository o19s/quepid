# frozen_string_literal: true

require 'test_helper'

module Api
  module V1
    module Import
      module Queries
        class InformationNeedsControllerTest < ActionController::TestCase
          let(:user)  { users(:random) }
          let(:acase) { cases(:import_ratings_case) }
          let(:query) { queries(:import_ratings_query) }

          before do
            @controller = Api::V1::Import::Queries::InformationNeedsController.new

            login_user user
          end

          describe '#create' do
            test 'ignores blank records from older information need exports' do
              csv_text = "query,information_need\n\n#{query.query_text},Updated information need\n\n"

              assert_no_difference 'Query.count' do
                post :create, params: { case_id: acase.id, csv_text: csv_text }
              end

              assert_response :ok
              assert_equal 'Updated information need', query.reload.information_need
            end

            test 'updates queries with information needs' do
              acase.queries = []
              acase.save!

              queries = [
                {
                  query_text:       'star wars',
                  information_need: 'The original epic star wars movie',
                },
                {
                  query_text:       'tough times on hoth',
                  information_need: 'The Empire Strikes back movie',
                },
                {
                  query_text:       'tatooine in star wars',
                  information_need: 'Any of the star wars movies mentioning tatooine, plus the mandalorian and story of boba fett',
                },
                {
                  query_text:       'star trek',
                  information_need: 'The star trek movies, but definitly not any star wars movies.',
                }
              ]

              queries.each do |q|
                query = Query.new(query_text: q[:query_text])
                query.case = acase
                query.save!
                q[:query_id] = query.id
                acase.queries << query
              end

              csv_text = 'query,information_need\n'
              queries.each do |q|
                csv_text += "#{q[:query_text]}, #{q[:information_need]}\n"
              end

              acase.save!

              assert_no_difference 'acase.queries.count' do
                post :create, params: { case_id: acase.id, csv_text: csv_text }

                assert_response :ok
              end
            end

            test 'handles double quotes around comma in the text' do
              acase.queries = []
              acase.save!

              queries = [
                {
                  query_text:       'pandas',
                  information_need: '"Looking for eats, shoots, and leaves."',
                }
              ]

              queries.each do |q|
                query = Query.new(query_text: q[:query_text])
                query.case = acase
                query.save!
                q[:query_id] = query.id
                acase.queries << query
              end

              csv_text = 'query,information_need\n'
              queries.each do |q|
                csv_text += "#{q[:query_text]}, #{q[:information_need]}\n"
              end

              acase.save!

              assert_no_difference 'acase.queries.count' do
                post :create, params: { case_id: acase.id, csv_text: csv_text }

                assert_response :ok
              end
            end

            test 'throws an error where the query does not exist' do
              acase.queries = []
              acase.save!

              queries = [
                {
                  query_text:       'star wars',
                  information_need: 'The original epic star wars movie',
                }
              ]

              queries.each do |q|
                query = Query.new(query_text: q[:query_text])
                query.case = acase
                query.save!
                acase.queries << query
              end
              acase.save!

              queries << {
                query_text:       'boxing movie',
                information_need: 'Rocky series.',
              }

              csv_text = 'query,information_need'
              queries.each do |q|
                csv_text += "#{q[:query_text]}, #{q[:information_need]}\n"
              end
              assert_no_difference 'acase.queries.count' do
                post :create, params: { case_id: acase.id, csv_text: csv_text }

                assert_response :unprocessable_entity
                assert_equal "Didn't find this query for the case: boxing movie", response.parsed_body['message']
              end
            end

            test 'creates missing queries when create_queries is true' do
              acase.queries = []
              acase.save!

              queries = [
                {
                  query_text:       'star wars',
                  information_need: 'The original epic star wars movie',
                }
              ]

              queries.each do |q|
                query = Query.new(query_text: q[:query_text])
                query.case = acase
                query.save!
                acase.queries << query
              end
              acase.save!

              queries << {
                query_text:       'boxing movie',
                information_need: 'Rocky series.',
              }

              csv_text = 'query,information_need'
              queries.each do |q|
                csv_text += "#{q[:query_text]}, #{q[:information_need]}\n"
              end
              assert_difference 'acase.queries.count' do
                post :create, params: { case_id: acase.id, csv_text: csv_text, create_queries: true }

                assert_response :ok
              end
            end

            test 'trims a space after the header comma instead of clearing the need' do
              query.update!(information_need: 'original need')
              csv_text = "query, information_need\n#{query.query_text},Updated information need\n"

              assert_no_difference 'Query.count' do
                post :create, params: { case_id: acase.id, csv_text: csv_text }

                assert_response :ok
              end

              assert_equal 'Updated information need', query.reload.information_need
            end

            test 'trims padded query text instead of creating another query' do
              query.update!(information_need: 'original need')
              csv_text = "query,information_need\n  #{query.query_text}  ,  Updated information need  \n"

              assert_no_difference 'Query.count' do
                post :create, params: { case_id: acase.id, csv_text: csv_text, create_queries: true }

                assert_response :ok
              end

              assert_equal 'Updated information need', query.reload.information_need
              assert_nil Query.find_by(query_text: "  #{query.query_text}  ", case: acase)
            end
          end
        end
      end
    end
  end
end
