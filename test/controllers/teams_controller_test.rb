# frozen_string_literal: true

require 'test_helper'

class TeamsControllerTest < ActionDispatch::IntegrationTest
  before do
    @user = users(:doug)
    @team = teams(:valid)
    login_user_for_integration_test @user
  end

  test 'renders the suggestion row template the member autocomplete fills in' do
    get team_path(@team)

    assert_response :success
    assert_select '[data-controller="team-member-autocomplete"] template[data-team-member-autocomplete-target="itemTemplate"]' do
      assert_select '.autocomplete-item[data-action="click->team-member-autocomplete#select"]', count: 1 do
        assert_select 'img.autocomplete-avatar', count: 1
        assert_select '.autocomplete-details .autocomplete-name', count: 1
        assert_select '.autocomplete-details .autocomplete-email', count: 1
      end
    end
  end

  test 'case list loads latest score summaries in one query and preserves displayed values' do
    previous_bullet = Bullet.enable?
    Bullet.enable = false
    @team.cases.clear
    3.times do |index|
      kase = Case.create!(case_name: "Score summary #{index}", owner: @user)
      @team.cases << kase
      kase.scores.create!(score: 0.1, user: @user, updated_at: 2.days.ago)
      kase.scores.create!(score: 0.5 + (index / 10.0), user: @user, updated_at: 1.day.ago)
    end
    unscored = Case.create!(case_name: 'Never scored', owner: @user)
    @team.cases << unscored
    score_queries = []
    subscriber = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql]
      score_queries << sql if sql.match?(/\ASELECT.*(?:FROM|JOIN) [`"]?case_scores/i)
    end

    ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') do
      get team_path(@team)
    end

    assert_response :success
    assert_equal 1, score_queries.size, score_queries.join("\n")
    [ '0.500', '0.600', '0.700' ].each do |score|
      assert_select 'td', text: score
    end
    assert_select 'td', text: 'Never Run'
    assert_select 'td', text: @user.fullname, minimum: 3
    assert_not score_queries.first.match?(/SELECT [`"]?case_scores[`"]?\.\*/i)
  ensure
    Bullet.enable = previous_bullet
  end

  test 'case list marks a case whose latest run left results unrated, as the case listing does' do
    @team.cases.clear
    unrated = Case.create!(case_name: 'Team frog unrated', owner: @user)
    unrated.scores.create!(score: 0.5, user: @user, all_rated: false)
    rated = Case.create!(case_name: 'Team frog rated', owner: @user)
    rated.scores.create!(score: 0.5, user: @user, all_rated: true)
    @team.cases << unrated << rated

    get team_path(@team)

    assert_response :success
    assert_select 'tr', text: /Team frog unrated/ do
      assert_select '[title="Hop to it! There are unrated results!"]', count: 1
    end
    assert_select 'tr', text: /Team frog rated/ do
      assert_select '[title="Hop to it! There are unrated results!"]', count: 0
    end
  end

  test 'case list shows the last run as a relative time, as the case listing does' do
    @team.cases.clear
    kase = Case.create!(case_name: 'Team relative last run', owner: @user)
    run_at = 2.hours.ago.change(usec: 0)
    kase.scores.create!(score: 0.5, user: @user, created_at: run_at, updated_at: run_at)
    @team.cases << kase

    get team_path(@team)

    assert_response :success
    assert_select 'tbody tr time[data-local="time-ago"][datetime=?]', run_at.utc.iso8601
  end

  test 'case, book, scorer and search endpoint lists load their counts without a query per row' do
    other_team = Team.create!(name: 'Count sharing team')
    @team.cases.clear
    @team.books.clear
    @team.scorers.clear
    3.times do |index|
      owner = User.create!(name: "Count owner #{index}", email: "count-owner-#{index}@example.com", password: 'password')
      kase = Case.create!(case_name: "Counted case #{index}", owner: owner)
      @team.cases << kase
      other_team.cases << kase if index.zero?
      (index + 1).times do |query_index|
        query = kase.queries.create!(query_text: "counted #{index}-#{query_index}")
        query.ratings.create!(doc_id: 'doc', rating: 1)
      end

      book = Book.create!(name: "Counted book #{index}", owner: owner)
      @team.books << book
      other_team.books << book if index.zero?
      (index + 2).times do |pair_index|
        pair = book.query_doc_pairs.create!(query_text: 'counted', doc_id: "doc-#{pair_index}")
        pair.judgements.create!(rating: 1, user: owner)
      end
      book.cases << kase

      scorer = Scorer.create!(name: "Counted scorer #{index}", owner: owner, scale: [ 0, 1 ])
      @team.scorers << scorer
      other_team.scorers << scorer if index.zero?
      kase.update!(scorer: scorer)

      endpoint = SearchEndpoint.create!(name: "Counted endpoint #{index}", owner: owner, search_engine: 'solr',
                                        endpoint_url: "http://example.com/counted-#{index}", api_method: 'JSONP')
      @team.search_endpoints << endpoint
      other_team.search_endpoints << endpoint if index.zero?
      kase.tries.first.update!(search_endpoint: endpoint)
      kase.tries.create!(try_number: 2, search_endpoint: endpoint) if index.zero?
    end
    per_row_counts = []
    subscriber = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql]
      per_row_counts << sql if sql.match?(/\ASELECT COUNT\(.*[`"]?(?:case_id|book_id|scorer_id|search_endpoint_id)[`"]? = (?:\d+|\?|\$\d+)\z/i)
    end

    ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') do
      get team_path(@team)
    end

    assert_response :success
    assert_empty per_row_counts, per_row_counts.join("\n")
    assert_select 'tr', text: /Counted case 0/ do
      assert_select 'td:nth-child(4)', text: '1' # queries
      assert_select 'td:nth-child(8)', text: '1' # judgements
      assert_select '.badge', text: '2 teams'
    end
    assert_select 'tr', text: /Counted case 2/ do
      assert_select 'td:nth-child(4)', text: '3'
      assert_select 'td:nth-child(8)', text: '3'
      assert_select '.badge', text: '1 team'
    end
    assert_select 'tr', text: /Counted book 0/ do
      assert_select '.badge', text: '2 Judgements'
      assert_select '.badge', text: '1 case'
      assert_select '.badge', text: '2 teams'
    end
    assert_select 'tr', text: /Counted book 2/ do
      assert_select '.badge', text: '4 Judgements'
      assert_select '.badge', text: '1 team'
    end
    assert_select 'tr', text: /Counted scorer 0/ do
      assert_select '.badge', text: '1 case'
      assert_select '.badge', text: '2 teams'
    end
    assert_select 'tr', text: /Counted scorer 1/ do
      assert_select '.badge', text: '1 team'
    end
    assert_select 'tr', text: /Counted endpoint 0/ do
      assert_select '.badge', text: '1 case' # two tries, one case
      assert_select '.badge', text: '2 teams'
    end
    assert_select 'tr', text: /Counted endpoint 1/ do
      assert_select '.badge', text: '1 case'
      assert_select '.badge', text: '1 team'
    end
  end

  test 'invalid creation renders validation errors with a Turbo-compatible status' do
    assert_no_difference 'Team.count' do
      post teams_path, params: { team: { name: '' } }
    end
    assert_response :unprocessable_content
    assert_select 'form[action=?] input.is-invalid', teams_path
    assert_select '#error_explanation', /Name can't be blank/
  end

  test 'duplicate team names display the validation error and retain the entered name' do
    post teams_path, params: { team: { name: @team.name } }
    assert_response :unprocessable_content
    assert_select '#error_explanation', /Name has already been taken/
    assert_select 'input[name=?][value=?]', 'team[name]', @team.name
  end

  test 'successful creation redirects with see other' do
    post teams_path, params: { team: { name: 'Drive team' } }
    assert_response :see_other
    assert_redirected_to team_path(Team.last)
  end

  test 'management forms stay on HTTPS behind a proxy' do
    headers = { 'X-Forwarded-Proto' => 'https' }
    get new_team_path, headers: headers
    assert_response :success
    assert_select 'form[action=?]', teams_path do |forms|
      assert_not_equal 'false', forms.first['data-turbo']
    end

    post teams_path, params: { team: { name: '' } }, headers: headers
    assert_response :unprocessable_content
    assert_select 'form[action=?] input.is-invalid', teams_path

    post teams_path, params: { team: { name: 'HTTPS Drive team' } }, headers: headers
    assert_response :see_other
    assert_equal "https://www.example.com#{team_path(Team.last)}", response.location
  end

  describe 'show sections' do
    it 'paginates cases on their own page param and renders the pager' do
      @team.cases.clear
      (Pagy::OPTIONS[:limit] + 1).times { |index| @team.cases << Case.create!(case_name: "Paged case #{index}", owner: @user) }

      Bullet.enable = false
      get team_path(@team), params: { cases_page: 2 }
      Bullet.enable = true

      assert_response :success
      assert_equal 2, assigns(:pagy_cases).page
      assert_equal 1, assigns(:pagy_books).page
      assert_equal 1, assigns(:cases).size
      assert_select 'turbo-frame#team_lists nav a[href*="cases_page=1"][data-turbo-frame="team_lists"]'
    end

    it 'reloads the lists frame from each section filter form and sends other navigation to the page' do
      Bullet.enable = false
      get team_path(@team)
      Bullet.enable = true

      assert_response :success
      assert_select 'turbo-frame#team_lists[target=_top][data-turbo-action=advance]' do
        %w[cases books search_endpoints scorers].each do |section|
          assert_select "form[data-turbo-frame=team_lists]:has(input[name=#{section}_q])"
        end
      end
    end

    it 'carries the other sections filters along in each filter form' do
      Bullet.enable = false
      get team_path(@team), params: { cases_q: 'foo', books_archived: '1' }
      Bullet.enable = true

      assert_response :success
      assert_select 'form:has(input[name="cases_q"][type="text"])' do
        assert_select 'input[type="hidden"][name="books_archived"][value="1"]'
        assert_select 'input[type="hidden"][name="cases_q"]', count: 0
      end
      assert_select 'form:has(input[name="books_q"][type="text"])' do
        assert_select 'input[type="hidden"][name="cases_q"][value="foo"]'
        assert_select 'input[type="checkbox"][name="books_archived"][checked]'
        assert_select 'input[type="hidden"][name="books_archived"]', count: 0
      end
    end
  end

  describe 'cases search' do
    # `id` is an integer column. Matching it with LIKE made a search for "5"
    # return cases 15, 25 and 51 as well, and is a type error on PostgreSQL.
    it 'matches a numeric term against the case id exactly, not as a substring' do
      owner = users(:doug)
      wanted = nil
      [ 5, 15, 25 ].each do |id|
        Case.where(id: id).delete_all
        kase = Case.new(id: id, case_name: "Team search case #{('A'.ord + (id % 26)).chr}", owner: owner)
        kase.save!(validate: false)
        @team.cases << kase
        wanted = kase if 5 == id
      end

      Bullet.enable = false # narrowing to one case makes the view's eager load look unused
      get team_path(@team), params: { cases_q: '5' }
      Bullet.enable = true

      assert_response :success
      found = assigns(:cases).map(&:id)
      assert_includes found, wanted.id
      assert_not_includes found, 15
      assert_not_includes found, 25
    end

    it 'still matches on the case name and survives a non numeric term' do
      Bullet.enable = false
      get team_path(@team), params: { cases_q: 'definitely-no-such-case' }
      Bullet.enable = true

      assert_response :success
      assert_empty assigns(:cases)
    end
  end

  describe 'index' do
    it 'filters teams by name using the q param' do
      get teams_path, params: { q: 'valid' }

      assert_response :success
      assert_includes assigns(:teams), @team
    end

    it 'filters teams by name case insensitively' do
      acme = Team.create!(name: 'Acme')
      acme.members << @user

      get teams_path, params: { q: 'ACME' }

      assert_response :success
      assert_includes assigns(:teams), acme
    end

    it 'prompts a teamless user to create their first team instead of showing an empty table' do
      solo_user = User.create!(name: 'Solo', email: 'solo-teams-index@example.com', password: 'password')
      login_user_for_integration_test solo_user

      get teams_path

      assert_response :success
      assert_empty assigns(:teams)
      assert_select 'a[href=?]', new_team_path, text: /Create your first team/
    end
  end

  describe 'suggest_members' do
    it 'returns users with matching email from same teams' do
      # random user is already in the 'shared' team with random_1
      # random_1 is not in the 'valid' team, so should be suggested
      get suggest_members_team_path(@team), params: { query: 'random_1' }

      assert_response :success
      suggestions = response.parsed_body
      random_1_suggestion = suggestions.find { |s| 'random_1@example.com' == s['email'] }
      assert_not_nil random_1_suggestion
      assert_equal 'random_1@example.com', random_1_suggestion['email']
      assert random_1_suggestion.key?('name')
      assert random_1_suggestion.key?('display_name')
      assert random_1_suggestion.key?('avatar_url')
    end

    it 'returns users with matching email from same domain' do
      # autocomplete_user_1 has same domain as random user (example.com)
      autocomplete_user = users(:autocomplete_user_1)

      get suggest_members_team_path(@team), params: { query: 'autocomplete_user_1' }

      assert_response :success
      suggestions = response.parsed_body
      user_suggestion = suggestions.find { |s| s['email'] == autocomplete_user.email }
      assert_not_nil user_suggestion
      assert_equal 'autocomplete_user_1@example.com', user_suggestion['email']
    end

    it 'does not suggest users without an email (AI judges)' do
      judge = users(:judge_judy)
      shared_team = (@user.teams.to_a - [ @team ]).first
      shared_team.members << judge unless shared_team.members.exists?(judge.id)

      get suggest_members_team_path(@team), params: { query: 'judge judy' }

      assert_response :success
      assert_empty(response.parsed_body.select { |s| s['name'] == judge.name })
    end

    it 'excludes current team members from suggestions' do
      # doug is already a member of the valid team
      existing_member = users(:doug)

      get suggest_members_team_path(@team), params: { query: 'doug' }

      assert_response :success
      suggestions = response.parsed_body
      # Should not include doug since he's already in the team
      doug_in_suggestions = suggestions.any? { |s| s['email'] == existing_member.email }
      assert_not doug_in_suggestions
    end

    it 'does not return users from different domain who are not in shared teams' do
      # autocomplete_different_domain has different domain and is not in any teams with random
      different_domain_user = users(:autocomplete_different_domain)

      get suggest_members_team_path(@team), params: { query: 'different' }

      assert_response :success
      suggestions = response.parsed_body
      different_suggestion = suggestions.any? { |s| s['email'] == different_domain_user.email }
      assert_not different_suggestion
    end

    it 'searches by name as well as email' do
      # autocomplete_user_2 has name 'Bob Searchable'
      autocomplete_user = users(:autocomplete_user_2)

      get suggest_members_team_path(@team), params: { query: 'searchable' }

      assert_response :success
      suggestions = response.parsed_body
      bob_suggestion = suggestions.find { |s| s['email'] == autocomplete_user.email }

      assert_not_nil bob_suggestion
      assert_equal 'Bob Searchable', bob_suggestion['name']
    end

    it 'returns display_name which prioritizes name over email' do
      # autocomplete_user_1 has a name set
      autocomplete_user = users(:autocomplete_user_1)

      get suggest_members_team_path(@team), params: { query: 'alice' }

      assert_response :success
      suggestions = response.parsed_body
      alice_suggestion = suggestions.find { |s| s['email'] == autocomplete_user.email }

      assert_not_nil alice_suggestion
      assert_equal 'Alice Autocomplete', alice_suggestion['display_name']
    end
  end

  describe 'authorization' do
    it 'redirects when the user is not a member of the team' do
      foreign_team = teams(:another_shared_team)
      assert_not_includes foreign_team.members, @user

      get team_path(foreign_team)

      assert_redirected_to teams_path
    end

    it 'does not let a non-member rename a team' do
      foreign_team = teams(:another_shared_team)
      original_name = foreign_team.name

      patch team_path(foreign_team), params: { team: { name: 'Pwned' } }

      assert_redirected_to teams_path
      assert_equal original_name, foreign_team.reload.name
    end

    it 'does not let a non-member view the settings page' do
      foreign_team = teams(:another_shared_team)

      get edit_team_path(foreign_team)

      assert_redirected_to teams_path
    end

    it 'does not let a non-member delete a team' do
      foreign_team = teams(:another_shared_team)

      delete team_path(foreign_team)

      assert_redirected_to teams_path
      assert Team.exists?(foreign_team.id)
    end
  end

  describe 'edit' do
    it 'renders the settings page' do
      get edit_team_path(@team)

      assert_response :success
      assert_select 'form[action=?]', team_path(@team), count: 2
      assert_select 'form input[name="_method"][value="patch"]'
      assert_select 'form input[name="_method"][value="delete"]'
    end
  end

  describe 'update' do
    it 'renames the team and redirects to the show page' do
      patch team_path(@team), params: { team: { name: 'Renamed team' } }

      assert_redirected_to team_path(@team)
      assert_equal 'Renamed team', @team.reload.name
    end

    it 're-renders the settings page with errors when the name is invalid' do
      other_team = Team.create!(name: 'Taken name')

      patch team_path(@team), params: { team: { name: other_team.name } }

      assert_response :unprocessable_content
      assert_select '#error_explanation', /Name has already been taken/
    end
  end

  describe 'destroy' do
    it 'deletes the team and redirects to the teams list' do
      delete team_path(@team)

      assert_redirected_to teams_path
      assert_not Team.exists?(@team.id)
    end
  end

  describe 'share_case' do
    it 'shares a case the user has access to with one of their teams' do
      kase = cases(:one)
      assert_not @team.cases.exists?(kase.id)

      post share_case_teams_path, params: { team_id: @team.id, case_id: kase.id }

      assert_redirected_to teams_path
      assert @team.reload.cases.exists?(kase.id)
      assert_match(/shared with/, flash[:notice])
    end

    it 'sets an alert when the case is already shared with the team' do
      kase = cases(:shared_through_owned_team)
      assert @team.cases.exists?(kase.id)

      post share_case_teams_path, params: { team_id: @team.id, case_id: kase.id }

      assert_redirected_to teams_path
      assert_match(/already shared/, flash[:alert])
    end

    it 'sets an alert when the user does not have access to the case' do
      kase = cases(:shared_case)
      assert_not @user.cases_involved_with.exists?(id: kase.id)

      post share_case_teams_path, params: { team_id: @team.id, case_id: kase.id }

      assert_redirected_to teams_path
      assert_equal 'You do not have access to that case.', flash[:alert]
      assert_not @team.reload.cases.exists?(kase.id)
    end

    it 'sets an alert when the team does not belong to the current user' do
      foreign_team = teams(:another_shared_team)
      kase = cases(:one)

      post share_case_teams_path, params: { team_id: foreign_team.id, case_id: kase.id }

      assert_redirected_to teams_path
      assert_not foreign_team.reload.cases.exists?(kase.id)
    end
  end

  describe 'unshare_case' do
    it 'unshares a case the user has access to from one of their teams' do
      kase = cases(:shared_through_owned_team)
      assert @team.cases.exists?(kase.id)

      post unshare_case_teams_path, params: { team_id: @team.id, case_id: kase.id }

      assert_redirected_to teams_path
      assert_not @team.reload.cases.exists?(kase.id)
      assert_match(/unshared from/, flash[:notice])
    end

    it 'sets an alert when the case is not shared with the team' do
      kase = cases(:one)
      assert_not @team.cases.exists?(kase.id)

      post unshare_case_teams_path, params: { team_id: @team.id, case_id: kase.id }

      assert_redirected_to teams_path
      assert_match(/is not shared with/, flash[:alert])
    end

    it 'sets an alert when the user does not have access to the case' do
      kase = cases(:shared_case)

      post unshare_case_teams_path, params: { team_id: @team.id, case_id: kase.id }

      assert_redirected_to teams_path
      assert_equal 'You do not have access to that case.', flash[:alert]
    end
  end

  describe 'share_book' do
    it 'shares a book the user has access to with one of their teams' do
      book = books(:james_bond_movies)
      assert_not @team.books.exists?(book.id)

      post share_book_teams_path, params: { team_id: @team.id, book_id: book.id }

      assert_redirected_to teams_path
      assert @team.reload.books.exists?(book.id)
      assert_match(/shared with/, flash[:notice])
    end

    it 'sets an alert when the book is already shared with the team' do
      shared_team = teams(:shared)
      book = books(:james_bond_movies)
      assert shared_team.books.exists?(book.id)

      post share_book_teams_path, params: { team_id: shared_team.id, book_id: book.id }

      assert_redirected_to teams_path
      assert_match(/already shared/, flash[:alert])
    end

    it 'sets an alert when the user does not have access to the book' do
      book = books(:book_of_comedy_films)
      assert_not @user.books_involved_with.exists?(id: book.id)

      post share_book_teams_path, params: { team_id: @team.id, book_id: book.id }

      assert_redirected_to teams_path
      assert_equal 'You do not have access to that book.', flash[:alert]
    end
  end

  describe 'unshare_book' do
    it 'unshares a book the user has access to from one of their teams' do
      shared_team = teams(:shared)
      book = books(:james_bond_movies)
      assert shared_team.books.exists?(book.id)

      post unshare_book_teams_path, params: { team_id: shared_team.id, book_id: book.id }

      assert_redirected_to teams_path
      assert_not shared_team.reload.books.exists?(book.id)
      assert_match(/unshared from/, flash[:notice])
    end

    it 'sets an alert when the book is not shared with the team' do
      book = books(:james_bond_movies)
      assert_not @team.books.exists?(book.id)

      post unshare_book_teams_path, params: { team_id: @team.id, book_id: book.id }

      assert_redirected_to teams_path
      assert_match(/is not shared with/, flash[:alert])
    end
  end

  describe 'share_search_endpoint' do
    it 'rejects sharing a static endpoint with a clear alert' do
      endpoint = search_endpoints(:one)
      endpoint.update_column(:search_engine, 'static')
      original_teams = endpoint.team_ids
      post share_search_endpoint_teams_path, params: { team_id: @team.id, search_endpoint_id: endpoint.id }
      assert_redirected_to teams_path
      assert_equal SearchEndpoint::TEAM_SHARING_MESSAGE, flash[:alert]
      assert_equal original_teams.sort, endpoint.reload.team_ids.sort
    end

    it 'shares a search endpoint the user has access to with one of their teams' do
      search_endpoint = search_endpoints(:one)
      assert_not @team.search_endpoints.exists?(search_endpoint.id)

      post share_search_endpoint_teams_path, params: { team_id: @team.id, search_endpoint_id: search_endpoint.id }

      assert_redirected_to teams_path
      assert @team.reload.search_endpoints.exists?(search_endpoint.id)
      assert_match(/shared with/, flash[:notice])
    end

    it 'sets an alert when the search endpoint is already shared with the team' do
      shared_team = teams(:shared)
      search_endpoint = search_endpoints(:one)
      assert shared_team.search_endpoints.exists?(search_endpoint.id)

      post share_search_endpoint_teams_path, params: { team_id: shared_team.id, search_endpoint_id: search_endpoint.id }

      assert_redirected_to teams_path
      assert_match(/already shared/, flash[:alert])
    end

    it 'sets an alert when the user does not have access to the search endpoint' do
      search_endpoint = search_endpoints(:two)
      assert_not @user.search_endpoints_involved_with.exists?(id: search_endpoint.id)

      post share_search_endpoint_teams_path, params: { team_id: @team.id, search_endpoint_id: search_endpoint.id }

      assert_redirected_to teams_path
      assert_equal 'You do not have access to that search endpoint.', flash[:alert]
    end
  end

  describe 'embedders' do
    let(:shared_team) { teams(:shared) }
    let(:embedder)    { embedders(:openai_small) }

    it 'lists the embedders shared with the team, with how many cases use each' do
      cases(:shared_with_team).update!(embedder: embedder)

      # The page's cases and books lists trip Bullet on their own (as in 'cases search').
      Bullet.enable = false
      get team_path(shared_team)
      Bullet.enable = true

      assert_response :success
      assert_select 'td a', text: embedder.name
      assert_select 'td a', text: embedders(:private_ollama).name, count: 0
      assert_select 'button.badge', text: '1 case'
    end
  end

  describe 'unshare_embedder' do
    let(:shared_team) { teams(:shared) }
    let(:embedder)    { embedders(:openai_small) }

    it 'unshares an embedder from the team, leaving the cases that use it alone' do
      acase = cases(:shared_with_team)
      acase.update!(embedder: embedder)
      assert shared_team.embedders.exists?(embedder.id)

      post unshare_embedder_teams_path, params: { team_id: shared_team.id, embedder_id: embedder.id }

      assert_redirected_to teams_path
      assert_not shared_team.reload.embedders.exists?(embedder.id)
      assert_equal embedder.id, acase.reload.embedder_id
      assert_match(/unshared from/, flash[:notice])
    end

    it 'sets an alert when the embedder is not shared with the team' do
      assert_not @team.embedders.exists?(embedder.id)

      post unshare_embedder_teams_path, params: { team_id: @team.id, embedder_id: embedder.id }

      assert_redirected_to teams_path
      assert_match(/is not shared with/, flash[:alert])
    end

    it 'denies an embedder the user has no access to' do
      post unshare_embedder_teams_path, params: { team_id: shared_team.id, embedder_id: embedders(:private_ollama).id }

      assert_match(/do not have access/, flash[:alert])
    end
  end

  describe 'unshare_search_endpoint' do
    it 'unshares a search endpoint the user has access to from one of their teams' do
      shared_team = teams(:shared)
      search_endpoint = search_endpoints(:one)
      assert shared_team.search_endpoints.exists?(search_endpoint.id)

      post unshare_search_endpoint_teams_path, params: { team_id: shared_team.id, search_endpoint_id: search_endpoint.id }

      assert_redirected_to teams_path
      assert_not shared_team.reload.search_endpoints.exists?(search_endpoint.id)
      assert_match(/unshared from/, flash[:notice])
    end

    it 'sets an alert when the search endpoint is not shared with the team' do
      search_endpoint = search_endpoints(:one)
      assert_not @team.search_endpoints.exists?(search_endpoint.id)

      post unshare_search_endpoint_teams_path, params: { team_id: @team.id, search_endpoint_id: search_endpoint.id }

      assert_redirected_to teams_path
      assert_match(/is not shared with/, flash[:alert])
    end
  end

  describe 'archive_case' do
    it 'archives a case associated with the team and assigns the current user as owner' do
      kase = cases(:shared_through_owned_team)
      assert @team.cases.exists?(kase.id)
      assert_not kase.archived

      post archive_case_team_path(@team, case_id: kase.id)

      assert_redirected_to team_path(@team)
      kase.reload
      assert kase.archived
      assert_equal @user, kase.owner
      assert_match(/archived/, flash[:notice])
    end

    it 'sets an alert when the case is not associated with the team' do
      kase = cases(:shared_case)

      post archive_case_team_path(@team, case_id: kase.id)

      assert_redirected_to team_path(@team)
      assert_match(/is not associated with this team/, flash[:alert])
      assert_not kase.reload.archived
    end
  end

  describe 'unarchive_case' do
    it 'unarchives a case associated with the team' do
      kase = cases(:shared_through_owned_team)
      kase.update!(archived: true)
      assert @team.cases.exists?(kase.id)

      post unarchive_case_team_path(@team, case_id: kase.id)

      assert_redirected_to team_path(@team)
      assert_not kase.reload.archived
      assert_match(/unarchived/, flash[:notice])
    end

    it 'sets an alert when the case is not associated with the team' do
      kase = cases(:shared_case)

      post unarchive_case_team_path(@team, case_id: kase.id)

      assert_redirected_to team_path(@team)
      assert_match(/is not associated with this team/, flash[:alert])
    end
  end

  describe 'archive_search_endpoint' do
    it 'archives a search endpoint associated with the team and assigns the current user as owner' do
      shared_team = teams(:shared)
      search_endpoint = search_endpoints(:one)
      login_user_for_integration_test @user
      assert shared_team.search_endpoints.exists?(search_endpoint.id)
      assert_not search_endpoint.archived

      post archive_search_endpoint_team_path(shared_team, search_endpoint_id: search_endpoint.id)

      assert_redirected_to team_path(shared_team)
      search_endpoint.reload
      assert search_endpoint.archived
      assert_equal @user, search_endpoint.owner
      assert_match(/archived/, flash[:notice])
    end

    it 'sets an alert when the search endpoint is not associated with the team' do
      search_endpoint = search_endpoints(:one)

      post archive_search_endpoint_team_path(@team, search_endpoint_id: search_endpoint.id)

      assert_redirected_to team_path(@team)
      assert_match(/is not associated with this team/, flash[:alert])
      assert_not search_endpoint.reload.archived
    end
  end

  describe 'unarchive_search_endpoint' do
    it 'unarchives a search endpoint associated with the team' do
      shared_team = teams(:shared)
      search_endpoint = search_endpoints(:one)
      search_endpoint.update!(archived: true)

      post unarchive_search_endpoint_team_path(shared_team, search_endpoint_id: search_endpoint.id)

      assert_redirected_to team_path(shared_team)
      assert_not search_endpoint.reload.archived
      assert_match(/unarchived/, flash[:notice])
    end

    it 'sets an alert when the search endpoint is not associated with the team' do
      search_endpoint = search_endpoints(:one)

      post unarchive_search_endpoint_team_path(@team, search_endpoint_id: search_endpoint.id)

      assert_redirected_to team_path(@team)
      assert_match(/is not associated with this team/, flash[:alert])
    end
  end

  describe 'remove_case' do
    it 'removes a case associated with the team' do
      kase = cases(:shared_through_owned_team)
      assert @team.cases.exists?(kase.id)

      delete case_team_path(@team, case_id: kase.id)

      assert_redirected_to team_path(@team)
      assert_not @team.reload.cases.exists?(kase.id)
      assert_match(/removed from the team/, flash[:notice])
    end

    it 'sets an alert when the case is not associated with the team' do
      kase = cases(:shared_case)

      delete case_team_path(@team, case_id: kase.id)

      assert_redirected_to team_path(@team)
      assert_match(/is not associated with this team/, flash[:alert])
    end
  end

  describe 'add_member' do
    it 'adds an existing user to the team' do
      new_member = users(:random_1)
      assert_not @team.members.exists?(new_member.id)

      post members_team_path(@team), params: { email: new_member.email }

      assert_redirected_to team_path(@team)
      assert @team.reload.members.exists?(new_member.id)
      assert_match(/added to the team/, flash[:notice])
    end

    it 'sets an alert when the user is already a member' do
      post members_team_path(@team), params: { email: @user.email }

      assert_redirected_to team_path(@team)
      assert_match(/is already a member of this team/, flash[:alert])
    end

    it 'sets an alert when no user is found and signups are disabled' do
      original_signup_enabled = Rails.application.config.signup_enabled
      Rails.application.config.signup_enabled = false

      post members_team_path(@team), params: { email: 'nobody@example.com' }

      assert_redirected_to team_path(@team)
      assert_match(/Signups are disabled/, flash[:alert])
    ensure
      Rails.application.config.signup_enabled = original_signup_enabled
    end

    it 'invites a new user and adds them to the team when signups are enabled' do
      original_signup_enabled = Rails.application.config.signup_enabled
      Rails.application.config.signup_enabled = true

      assert_difference('User.count', 1) do
        post members_team_path(@team), params: { email: 'brand-new-member@example.com' }
      end

      assert_redirected_to team_path(@team)
      invited_member = User.find_by(email: 'brand-new-member@example.com')
      assert_not_nil invited_member
      assert @team.reload.members.exists?(invited_member.id)
    ensure
      Rails.application.config.signup_enabled = original_signup_enabled
    end
  end

  describe 'remove_member' do
    it 'redirects self-removal to the accessible teams list' do
      delete member_team_path(@team, member_id: @user.id)

      assert_response :see_other
      assert_redirected_to teams_path
      assert_not @team.reload.members.exists?(@user.id)
      follow_redirect!
      assert_response :ok
    end

    it 'does not redirect an inaccessible team back to itself' do
      @team.members.delete(@user)

      get team_path(@team), headers: { 'HTTP_REFERER' => team_url(@team) }

      assert_response :see_other
      assert_redirected_to teams_path
      follow_redirect!
      assert_response :ok
    end

    it 'removes a member from the team' do
      shared_team = teams(:shared)
      member = users(:random)
      assert shared_team.members.exists?(member.id)

      delete member_team_path(shared_team, member_id: member.id)

      assert_redirected_to team_path(shared_team)
      assert_not shared_team.reload.members.exists?(member.id)
      assert_match(/removed from the team/, flash[:notice])
    end

    it 'sets an alert when the user is not a member of the team' do
      non_member = users(:random)
      assert_not @team.members.exists?(non_member.id)

      delete member_team_path(@team, member_id: non_member.id)

      assert_redirected_to team_path(@team)
      assert_match(/is not a member of this team/, flash[:alert])
    end
  end
end
