# frozen_string_literal: true

require 'test_helper'

class RreRatingsRoundTripTest < ActionDispatch::IntegrationTest
  let(:acase) { cases(:queries_case) }
  let(:user) { users(:random) }

  test 'ratings exported as RRE import back into a new case' do
    post users_login_url params: { user: { email: user.email, password: 'password' }, format: :json }

    get "/api/export/ratings/#{acase.id}", params: { file_format: 'rre' }, as: :json
    assert_response :ok

    new_case = Case.create!(case_name: 'RRE round trip', owner: user, scorer: acase.scorer)

    post '/api/import/ratings', params: {
      case_id:     new_case.id,
      file_format: 'rre',
      rre_json:    response.body,
    }
    assert_response :ok

    expected = acase.queries.flat_map do |query|
      query.ratings.fully_rated.map { |r| [ query.query_text, r.doc_id, r.rating.to_i ] }
    end
    imported = new_case.queries.flat_map do |query|
      query.ratings.map { |r| [ query.query_text, r.doc_id, r.rating.to_i ] }
    end

    assert_not_empty expected
    assert_equal expected.sort, imported.sort
  end
end
