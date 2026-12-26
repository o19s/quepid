# frozen_string_literal: true

require 'test_helper'

# A form posted with a bad CSRF token must tell the user, not hand Turbo a bare 422 page it can only answer by
# silently reloading.
class InvalidAuthenticityTokenTest < ActionDispatch::IntegrationTest
  before do
    login_user_for_integration_test users(:doug)
    @previous_forgery_protection = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
  end

  after do
    ActionController::Base.allow_forgery_protection = @previous_forgery_protection
  end

  test 'an HTML form post with a bad token goes back to the page with an alert' do
    assert_no_difference 'Team.count' do
      post teams_path, params:  { authenticity_token: 'bogus', team: { name: 'Never made' } },
                       headers: { 'HTTP_REFERER' => new_team_url }
    end

    assert_redirected_to new_team_url
    assert_response :see_other
    assert_equal 'Your session expired or the page was out of date. Please try again.', flash[:alert]
  end

  test 'without a referrer it goes to the home page' do
    post teams_path, params: { authenticity_token: 'bogus', team: { name: 'Never made' } }

    assert_redirected_to root_path
    assert_response :see_other
  end

  test 'a non-HTML request with a bad token still gets a 422' do
    post teams_path, params: { authenticity_token: 'bogus', team: { name: 'Never made' } }, as: :json

    assert_response :unprocessable_content
  end
end
