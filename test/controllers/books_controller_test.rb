# frozen_string_literal: true

require 'test_helper'

class BooksControllerTest < ActionDispatch::IntegrationTest
  let(:user) { users(:random) }
  let(:judge_judy) { users(:judge_judy) }
  let(:book) { books(:book_of_comedy_films) }
  let(:james_bond_movies) { books(:james_bond_movies) }
  let(:communal_scorer) { scorers(:communal_scorer) }

  test 'an existing book outside the user scope redirects without recording a view' do
    login_user_for_integration_test user
    private_book = Book.create!(name: 'Private book', owner: users(:doug), scale: [ 0, 1 ])

    assert_no_enqueued_jobs only: TrackBookViewedJob do
      get book_path(private_book)
    end

    assert_response :found
    assert_redirected_to books_path
    assert_equal "Could not retrieve book #{private_book.id}. Confirm that the book has been shared with you via a team you are a member of!", flash[:alert]
  end

  test 'running an unknown judge redirects without enqueueing evaluation' do
    login_user_for_integration_test user

    assert_no_enqueued_jobs only: RunJudgeJudyJob do
      patch run_judge_judy_book_path(james_bond_movies, ai_judge_id: 999_999_999)
    end

    assert_response :see_other
    assert_redirected_to book_path(james_bond_movies)
    assert_equal 'AI Judge not found.', flash[:alert]
  end

  test 'running and cancelling reject a judge outside the selected book' do
    login_user_for_integration_test user
    james_bond_movies.ai_judges.delete(judge_judy)

    assert_no_enqueued_jobs only: RunJudgeJudyJob do
      [ run_judge_judy_book_path(james_bond_movies, ai_judge_id: judge_judy.id),
        cancel_judge_judy_book_path(james_bond_movies, ai_judge_id: judge_judy.id) ].each do |path|
        patch path

        assert_response :see_other
        assert_redirected_to book_path(james_bond_movies)
        assert_equal 'AI Judge not found.', flash[:alert]
      end
    end
  end

  test 'removing an AI judge from a book keeps its judgements' do
    login_user_for_integration_test user
    Judgement.create!(user: judge_judy, query_doc_pair: query_doc_pairs(:jbm_qdp3), rating: 1)

    assert_no_difference -> { james_bond_movies.judgements.where(user: judge_judy).count } do
      delete remove_ai_judge_book_path(james_bond_movies, ai_judge_id: judge_judy.id)
    end

    assert_redirected_to book_path(james_bond_movies)
    assert_equal 'Removed Judge Judy from this book; 1 judgement kept.', flash[:notice]
    assert_not_includes james_bond_movies.reload.ai_judges, judge_judy
  end

  test 'removing an AI judge with no judgements says none were kept' do
    login_user_for_integration_test user

    delete remove_ai_judge_book_path(james_bond_movies, ai_judge_id: judge_judy.id)

    assert_equal 'Removed Judge Judy from this book; 0 judgements kept.', flash[:notice]
  end

  test 'removing an AI judge cancels its in-flight judging' do
    login_user_for_integration_test user
    job = SolidQueue::Job.create!(
      active_job_id: SecureRandom.uuid,
      class_name:    'RunJudgeJudyJob',
      queue_name:    'default',
      arguments:     {
        'arguments' => [
          { '_aj_globalid' => james_bond_movies.to_global_id.to_s },
          { '_aj_globalid' => judge_judy.to_global_id.to_s },
          nil
        ],
      }
    )

    delete remove_ai_judge_book_path(james_bond_movies, ai_judge_id: judge_judy.id)

    assert_redirected_to book_path(james_bond_movies)
    assert job.reload.arguments['quepid_cancelled']
  end

  test 'removing a judge that is not on the book is refused' do
    login_user_for_integration_test user
    stranger = AiJudge.create!(name: 'Stranger', owner: user)

    delete remove_ai_judge_book_path(james_bond_movies, ai_judge_id: stranger.id)

    assert_redirected_to book_path(james_bond_movies)
    assert_equal 'AI Judge not found.', flash[:alert]
  end

  test 'removing a judge the user cannot access is refused and offers no button' do
    login_user_for_integration_test user
    hidden_judge = AiJudge.create!(name: 'Hidden judge', owner: users(:doug))
    james_bond_movies.ai_judges << hidden_judge

    delete remove_ai_judge_book_path(james_bond_movies, ai_judge_id: hidden_judge.id)

    assert_redirected_to book_path(james_bond_movies)
    assert_equal 'AI Judge not found.', flash[:alert]
    assert_includes james_bond_movies.reload.ai_judges, hidden_judge

    get book_path(james_bond_movies)

    assert_select "form[action='#{remove_ai_judge_book_path(james_bond_movies, ai_judge_id: hidden_judge.id)}']", count: 0
  end

  test 'judge activity offers remove and delete-judgements buttons for an assigned judge with judgements' do
    login_user_for_integration_test user
    Judgement.create!(user: judge_judy, query_doc_pair: query_doc_pairs(:jbm_qdp3), rating: 1)

    get book_path(james_bond_movies)

    assert_select "form[action='#{remove_ai_judge_book_path(james_bond_movies, ai_judge_id: judge_judy.id)}']" \
                  "[data-turbo-confirm*='1 judgement will be kept'] button[aria-label]"
    assert_select "form[action='#{delete_ratings_by_assignee_book_path(james_bond_movies, user_id: judge_judy.id)}'] " \
                  'button[aria-label]'
  end

  test 'judge activity offers only delete-judgements for an unassigned judge or a human with judgements' do
    login_user_for_integration_test user
    james_bond_movies.ai_judges.delete(judge_judy)
    Judgement.create!(user: judge_judy, query_doc_pair: query_doc_pairs(:jbm_qdp3), rating: 1)

    get book_path(james_bond_movies)

    assert_select "form[action='#{remove_ai_judge_book_path(james_bond_movies, ai_judge_id: judge_judy.id)}']", count: 0
    assert_select "form[action='#{delete_ratings_by_assignee_book_path(james_bond_movies, user_id: judge_judy.id)}']"
    assert_select "form[action='#{delete_ratings_by_assignee_book_path(james_bond_movies, user_id: users(:doug).id)}']"
  end

  test 'successful settings update redirects with a notice' do
    login_user_for_integration_test user

    patch book_path(james_bond_movies), params: { book: { name: james_bond_movies.name } }

    assert_redirected_to book_path(james_bond_movies)
    assert_equal 'Book was successfully updated.', flash[:notice]
  end

  test 'invalid settings update renders populated edit data and preserves persisted settings' do
    login_user_for_integration_test user
    james_bond_movies.update!(owner: user)
    original_name = james_bond_movies.name
    original_teams = james_bond_movies.team_ids
    original_judges = james_bond_movies.ai_judge_ids
    previous_bullet = Bullet.enable?
    Bullet.enable = false

    # Membership assignment precedes name validation; submit the existing choices.
    patch book_path(james_bond_movies), params: { book: {
      name:         '',
      team_ids:     original_teams,
      ai_judge_ids: original_judges,
    } }

    assert_response :unprocessable_content
    assert_select '#error_explanation', /Name can't be blank/
    assert_nil flash[:notice]
    assert_select 'input[name="book[name]"][value=""]'
    assert_select 'form[action=?]', book_path(james_bond_movies)
    assert_equal original_name, james_bond_movies.reload.name
    assert_equal original_teams.sort, james_bond_movies.team_ids.sort
    assert_equal original_judges.sort, james_bond_movies.ai_judge_ids.sort
  ensure
    Bullet.enable = previous_bullet
  end

  test 'unchecked linking creates a book without changing existing case integration' do
    login_user_for_integration_test user
    origin = cases(:with_scorer)
    origin.update!(book: book, auto_populate_book_pairs: true, auto_populate_case_judgements: false)
    previous = origin.attributes.slice('book_id', 'auto_populate_book_pairs', 'auto_populate_case_judgements')
    assert_difference 'Book.count' do
      post books_path, params: { book: {
        name: 'Unlinked book', scorer_id: communal_scorer.id, origin_case_id: origin.id,
        link_the_case: '0', auto_populate_book_pairs: '0', auto_populate_case_judgements: '1'
      } }
    end
    assert_response :see_other
    assert_equal previous, origin.reload.attributes.slice(*previous.keys)
  end

  test 'checked linking saves both synchronization choices' do
    login_user_for_integration_test user
    origin = cases(:with_scorer)
    post books_path, params: { book: {
      name: 'Linked book', scorer_id: communal_scorer.id, origin_case_id: origin.id,
      link_the_case: '1', auto_populate_book_pairs: '1', auto_populate_case_judgements: '0'
    } }
    assert_response :see_other
    assert_equal Book.order(:id).last.id, origin.reload.book_id
    assert_predicate origin, :auto_populate_book_pairs?
    assert_not origin.auto_populate_case_judgements?
  end

  test 'invalid creation preserves the case integration and submitted choices' do
    login_user_for_integration_test user
    origin = cases(:with_scorer)
    assert_no_difference 'Book.count' do
      post books_path, params: { book: {
        name: 'Retry this book', scorer_id: '', origin_case_id: origin.id, team_ids: [ user.teams.first.id ],
        link_the_case: '1', auto_populate_book_pairs: '0', auto_populate_case_judgements: '1'
      } }
    end
    assert_response :unprocessable_content
    assert_select 'input#book_origin_case_id[value=?]', origin.id.to_s
    assert_select 'input#book_link_the_case[checked]'
    assert_select 'input#book_auto_populate_book_pairs:not([checked])'
    assert_select 'input#book_auto_populate_case_judgements[checked]'
    assert_select 'input[name="book[team_ids][]"][checked][value=?]', user.teams.first.id.to_s
    assert_select '[data-controller="case-book-synchronization"]'
  end

  test 'unlinked validation retry retains synchronization choices before relinking' do
    login_user_for_integration_test user
    origin = cases(:with_scorer)
    previous = origin.attributes.slice('book_id', 'auto_populate_book_pairs', 'auto_populate_case_judgements')
    submitted = { name: 'Relink after validation', scorer_id: '', origin_case_id: origin.id,
                  link_the_case: '0', auto_populate_book_pairs: '1', auto_populate_case_judgements: '0' }
    assert_no_difference 'Book.count' do
      post books_path, params: { book: submitted }
    end
    assert_response :unprocessable_content
    assert_equal previous, origin.reload.attributes.slice(*previous.keys)
    assert_select 'input#book_link_the_case:not([checked])'
    assert_select 'input#book_auto_populate_book_pairs[checked]'
    assert_select 'input#book_auto_populate_case_judgements:not([checked])'
    %w[auto_populate_book_pairs auto_populate_case_judgements].each do |name|
      assert_select "input[type=hidden][name='book[#{name}]']", count: 1 do
        assert_select '[data-case-book-synchronization-target="synchronizationFallback"]'
      end
    end

    post books_path, params: { book: submitted.merge(scorer_id: communal_scorer.id, link_the_case: '1') }
    assert_response :see_other
    assert_equal Book.order(:id).last.id, origin.reload.book_id
    assert_predicate origin, :auto_populate_book_pairs?
    assert_not origin.auto_populate_case_judgements?
  end

  test 'new book from a case selects the dropdown representative rather than a duplicate scorer' do
    login_user_for_integration_test user
    scorer = Scorer.create!(owner: user, name: 'First unique scale', scale: [ 81, 82 ], code: 'pass();')
    duplicate = Scorer.create!(owner: user, name: 'Second unique scale', scale: scorer.scale, code: 'pass();')
    get new_book_path, params: { origin_case_id: cases(:with_scorer).id, scorer_id: duplicate.id }

    assert_response :success
    assert_select 'select[name="book[scorer_id]"] option[selected][value=?]', scorer.id.to_s
    assert_select 'select[name="book[scorer_id]"] option[value=?]', duplicate.id.to_s, count: 0
  end

  test 'settings omit hidden judges and save the visible selection without losing hidden assignments' do
    login_user_for_integration_test user
    visible_team = user.teams.first
    hidden_team = Team.create!(name: 'Hidden judge team')
    hidden_judge = judge_judy.dup
    hidden_judge.name = 'Hidden judge'
    hidden_judge.connection = nil # judge_judy's isn't one this ownerless copy could pick
    hidden_judge.save!
    hidden_judge.teams = [ hidden_team ]
    judge_judy.teams = [ visible_team ]
    james_bond_movies.update!(owner: user)
    james_bond_movies.teams = [ visible_team, hidden_team ]
    james_bond_movies.ai_judges = [ judge_judy, hidden_judge ]

    previous_bullet = Bullet.enable?
    Bullet.enable = false
    get edit_book_path(james_bond_movies)
    assert_response :success
    assert_select 'input[type=checkbox][name="book[ai_judge_ids][]"][checked][value=?]', judge_judy.id.to_s
    assert_select 'input[type=checkbox][name="book[ai_judge_ids][]"][value=?]', hidden_judge.id.to_s, count: 0

    patch book_path(james_bond_movies), params: {
      book: { name: 'Saved settings', team_ids: [ visible_team.id ], ai_judge_ids: [ judge_judy.id ] },
    }
    assert_redirected_to book_path(james_bond_movies)
    assert_equal 'Saved settings', james_bond_movies.reload.name
    assert_equal [ judge_judy.id, hidden_judge.id ].sort, james_bond_movies.ai_judge_ids.sort
    assert_equal [ visible_team.id, hidden_team.id ].sort, james_bond_movies.team_ids.sort
  ensure
    Bullet.enable = previous_bullet
  end

  test 'update preserves hidden AI judges and accepts visible AI judges' do
    login_user_for_integration_test user
    james_bond_movies.update!(owner: user)
    james_bond_movies.ai_judges = [ judge_judy ]
    judge_judy.teams.clear
    patch book_path(james_bond_movies), params: { book: { ai_judge_ids: [] } }
    assert_redirected_to book_path(james_bond_movies)
    assert_equal [ judge_judy.id ], james_bond_movies.reload.ai_judge_ids

    judge_judy.teams << user.teams.first
    patch book_path(james_bond_movies), params: { book: { ai_judge_ids: [ judge_judy.id ] } }
    assert_redirected_to book_path(james_bond_movies)
    assert_equal [ judge_judy.id ], james_bond_movies.reload.ai_judge_ids
  end

  test 'update changes how judgements are merged' do
    login_user_for_integration_test user
    james_bond_movies.update!(owner: user)
    patch book_path(james_bond_movies), params: { book: { judgement_merge_rule: 'mean', judgement_merge_tier_list: 'human,ai' } }
    assert_redirected_to book_path(james_bond_movies)
    james_bond_movies.reload
    assert_predicate james_bond_movies, :judgement_merge_rule_mean?
    assert_equal %w[human ai], james_bond_movies.judgement_merge_tiers
  end

  test 'judgement_merging changes only how judgements are merged' do
    login_user_for_integration_test user
    james_bond_movies.update!(owner: user)
    james_bond_movies.ai_judges = [ judge_judy ]
    team_ids = james_bond_movies.team_ids

    patch judgement_merging_book_path(james_bond_movies),
          params: { book: { judgement_merge_rule: 'median', judgement_merge_tier_list: 'human,ai' } }

    assert_redirected_to book_path(james_bond_movies)
    james_bond_movies.reload
    assert_predicate james_bond_movies, :judgement_merge_rule_median?
    assert_equal %w[human ai], james_bond_movies.judgement_merge_tiers
    assert_equal [ judge_judy.id ], james_bond_movies.ai_judge_ids
    assert_equal team_ids, james_bond_movies.team_ids
  end

  test 'show displays the merge rule with an edit popup' do
    login_user_for_integration_test user
    james_bond_movies.update!(owner: user, judgement_merge_rule: 'mean')

    get book_path(james_bond_movies)

    assert_response :success
    assert_select 'dd', text: /Combined by Mean/
    assert_select 'button[data-bs-target="#judgement_merging_modal"][aria-label=?]', 'Change how judgements are merged'
    assert_select '#judgement_merging_modal form[action=?]', judgement_merging_book_path(james_bond_movies)
  end

  test 'judgement_merging rejects an unknown rule' do
    login_user_for_integration_test user
    james_bond_movies.update!(owner: user)

    patch judgement_merging_book_path(james_bond_movies), params: { book: { judgement_merge_rule: 'telepathy' } }

    assert_redirected_to book_path(james_bond_movies)
    assert_predicate james_bond_movies.reload, :judgement_merge_rule_quepid_classic?
  end

  test 'create rejects a foreign team without creating a book' do
    login_user_for_integration_test user
    foreign = Team.create!(name: 'Foreign team')
    assert_no_difference 'Book.count' do
      post books_path, params: { book: { name: 'Unauthorized', scorer_id: communal_scorer.id, team_ids: [ foreign.id ] } }
    end
    assert_response :not_found
  end

  test 'update rejects a foreign team without changing existing memberships' do
    login_user_for_integration_test user
    original = book.team_ids.sort
    foreign = Team.create!(name: 'Foreign team')
    patch book_path(book), params: { book: { team_ids: [ foreign.id ] } }
    assert_response :not_found
    assert_equal original, book.reload.team_ids.sort
  end

  test 'create rejects a human submitted as an AI judge' do
    login_user_for_integration_test user
    assert_no_difference 'Book.count' do
      post books_path, params: { book: { name: 'Unauthorized judge', scorer_id: communal_scorer.id, ai_judge_ids: [ user.id ] } }
    end
    assert_response :not_found
  end

  test 'update rejects an inaccessible AI judge before changing memberships' do
    login_user_for_integration_test user
    judge_judy.teams.clear
    original = book.team_ids.sort
    patch book_path(book), params: { book: { team_ids: [], ai_judge_ids: [ judge_judy.id ] } }
    assert_response :not_found
    assert_equal original, book.reload.team_ids.sort
  end

  describe 'running judge judy' do
    setup { register_default_openai_stubs }

    test 'specifying a limit of query/doc pairs' do
      login_user_for_integration_test user

      perform_enqueued_jobs do
        assert_difference 'james_bond_movies.judgements.count' do
          patch "/books/#{james_bond_movies.id}/run_judge_judy/#{judge_judy.id}", params: { number_of_pairs: 1 }
          follow_redirect!
          assert_equal "AI Judge #{judge_judy.name} will start evaluating query/doc pairs.", flash[:notice]
          # a bounded run isn't "judge all", so no kraken-unleashed celebration modal
          assert_no_match(/successModal/, response.body)
        end
      end
    end

    test 'requesting all to be judged overrides the limit setting and does all' do
      login_user_for_integration_test user
      perform_enqueued_jobs do
        patch "/books/#{james_bond_movies.id}/run_judge_judy/#{judge_judy.id}",
              params: { judge_all: 1, number_of_pairs: 1 }
        follow_redirect!
        assert_equal "AI Judge #{judge_judy.name} will start evaluating query/doc pairs.", flash[:notice]
        assert_equal james_bond_movies.query_doc_pairs.count, james_bond_movies.judgements.where(user: judge_judy).count
        # "judge all" mode should still trigger the kraken-unleashed celebration modal
        assert_match(/successModal/, response.body)
        # ...and that boolean must never leak out as a literal "true"/"false" flash alert
        assert_no_match(%r{alert.*>\s*(true|false)\s*</div>}m, response.body)
      end
    end
  end

  describe 'show' do
    let(:matt) { users(:matt) }
    let(:joe)  { users(:joe) }
    let(:jane) { users(:jane) }

    before do
      james_bond_movies.query_doc_pairs.each { |query_doc_pair| query_doc_pair.judgements.delete_all }
    end

    test 'shows the populating banner only while a sync for the book is in flight' do
      login_user_for_integration_test user

      get "/books/#{james_bond_movies.id}"
      assert_no_match 'Populating book from case', response.body

      job = queued_solid_queue_job PopulateBookJob, james_bond_movies, cases(:case_with_book), nil
      get "/books/#{james_bond_movies.id}"
      assert_match 'Populating book from case', response.body

      job.failed_with(RuntimeError.new('worker died'))
      get "/books/#{james_bond_movies.id}"
      assert_no_match 'Populating book from case', response.body
    end

    test 'shows the import banner only while an import is in flight, not for a failed import' do
      login_user_for_integration_test user
      # A failed import keeps its file for a retry; that alone must not read as in progress.
      james_bond_movies.import_file.attach(io: StringIO.new('{}'), filename: 'import.bin.zip')

      get "/books/#{james_bond_movies.id}"
      assert_no_match 'Import in progress', response.body

      queued_solid_queue_job ImportBookJob, user, james_bond_movies
      get "/books/#{james_bond_movies.id}"
      assert_match 'Import in progress', response.body
    end

    test 'flags unjudged pairs needing attention' do
      login_user_for_integration_test user

      get "/books/#{james_bond_movies.id}"

      assert_response :success
      assert_match 'Not Started', response.body
      assert_match 'Pairs with no judgements — highest priority', response.body
      assert_select '.card.border-danger .bi-exclamation-circle.text-danger'
      assert_select '.card.border-danger .bi-trophy.text-danger'
      # Nothing is in progress, but nothing is judged either, so In Progress stays yellow.
      assert_select '.card.border-warning .bi-hourglass-split.text-warning'
      assert_match 'Pairs with 1–2 judgements, need more', response.body
      assert_equal james_bond_movies.query_doc_pairs.count, assigns(:zero_judgement_count)
      assert_equal 0, assigns(:coverage_pct)
    end

    test 'praises rather than flags Not Started once every pair has a judgement' do
      login_user_for_integration_test user
      james_bond_movies.query_doc_pairs.each { |qdp| qdp.judgements.create! rating: 1, user: matt }

      get "/books/#{james_bond_movies.id}"

      assert_response :success
      assert_equal 0, assigns(:zero_judgement_count)
      assert_match 'Pairs with no judgements — good job!', response.body
      assert_no_match 'highest priority', response.body
      assert_select '.card.border-success .bi-check-circle.text-success'
      assert_select '.bi-exclamation-circle', count: 0
      # No pair has three judgements yet, so Fully Judged is still red and every pair is in progress.
      assert_select '.card.border-danger .bi-trophy.text-danger'
      assert_select '.card.border-warning .bi-hourglass-split.text-warning'
      assert_match 'Pairs with 1–2 judgements, need more', response.body
    end

    test 'shows Fully Judged in yellow while only some pairs have three judgements' do
      login_user_for_integration_test user
      first_pair = james_bond_movies.query_doc_pairs.first
      [ matt, joe, jane ].each { |judge| first_pair.judgements.create! rating: 1, user: judge }

      get "/books/#{james_bond_movies.id}"

      assert_response :success
      assert_select '.card.border-warning .bi-trophy.text-warning'
      assert_select '.progress-bar.bg-warning'
    end

    test 'shows the book as complete once every pair has three judgements' do
      login_user_for_integration_test user

      [ matt, joe, jane ].each do |judge|
        james_bond_movies.query_doc_pairs.each do |qdp|
          qdp.judgements.create! rating: 1, user: judge
        end
      end

      get "/books/#{james_bond_movies.id}"

      assert_response :success
      assert_match 'Fully Judged', response.body
      assert_equal 100, assigns(:coverage_pct)
      assert_select '.card.border-success .bi-trophy.text-success'
      assert_select '.progress-bar.bg-success'
      # Nothing is left not started or in progress, so both of those cards are green too.
      assert_select '.card.border-success .bi-check-circle.text-success', count: 2
      assert_select '.bi-hourglass-split', count: 0
      assert_match 'Pairs with 1–2 judgements, all done', response.body
      assert_no_match 'need more', response.body
    end

    test 'prompts to populate the book when it has no query/doc pairs' do
      login_user_for_integration_test user
      james_bond_movies.query_doc_pairs.delete_all

      get "/books/#{james_bond_movies.id}"

      assert_response :success
      assert_match 'No Query/Doc Pairs Available', response.body
    end

    test 'redirects an inaccessible book to the books page with sharing guidance' do
      login_user_for_integration_test user

      get '/books/99999'

      assert_redirected_to books_path
      assert_equal 'Could not retrieve book 99999. Confirm that the book has been shared with you via a team you are a member of!', flash[:alert]
    end
  end

  describe 'a judge with no connection' do
    setup do
      login_user_for_integration_test user
      james_bond_movies.update!(owner: user)
      judge_judy.update_column(:connection_id, nil) # its connection was destroyed outside the app
    end

    test 'refuses to run it' do
      assert_no_enqueued_jobs(only: RunJudgeJudyJob) do
        patch "/books/#{james_bond_movies.id}/run_judge_judy/#{judge_judy.id}", params: { number_of_pairs: 1 }
      end

      follow_redirect!
      assert_equal "AI Judge Judge Judy can't run: it has no connection (choose one on its page).", flash[:alert]
    end

    test 'disables its run button on the book page, saying why' do
      get book_path(james_bond_movies)

      assert_select "#judge-status-#{judge_judy.id} span[title=?] button[disabled] .bi-play-fill",
                    "Can't run: it has no connection (choose one on its page)"
    end
  end

  describe 'a judge limited to other scales than the book' do
    # james_bond_movies is on 0,1; this judge only predicts 0..3.
    let(:esci) do
      AiJudge.create!(name: 'ESCI Judge', owner: user, connection: llm_connection(owner: user), judge_options: { supported_scales: '0,1,2,3' })
    end

    setup do
      login_user_for_integration_test user
      james_bond_movies.update!(owner: user)
    end

    # Assigned before the judge was limited, which BooksAiJudge no longer allows.
    def assign_before_limit
      BooksAiJudge.new(book: james_bond_movies, ai_judge: esci).save!(validate: false)
    end

    test 'refuses to run it' do
      assign_before_limit

      assert_no_enqueued_jobs(only: RunJudgeJudyJob) do
        patch "/books/#{james_bond_movies.id}/run_judge_judy/#{esci.id}", params: { number_of_pairs: 1 }
      end

      follow_redirect!
      assert_equal "AI Judge ESCI Judge can't run: it can't rate this book's scale (0,1).", flash[:alert]
    end

    test 'disables its run button on the book page, saying why' do
      assign_before_limit

      get book_path(james_bond_movies)

      assert_select "#judge-status-#{esci.id} span[title=?] button[disabled] .bi-play-fill",
                    "Can't run: it can't rate this book's scale (0,1)"
    end

    test 'disables its checkbox in the book settings, unless it is already on the book' do
      previous_bullet = Bullet.enable?
      Bullet.enable = false # the edit page's known rated_query_doc_pairs count, see BooksController#edit
      esci # exists before the page renders

      get edit_book_path(james_bond_movies)
      assert_select "input[type=checkbox][name='book[ai_judge_ids][]'][value='#{esci.id}'][disabled]"

      assign_before_limit
      get edit_book_path(james_bond_movies)
      assert_select "input[type=checkbox][name='book[ai_judge_ids][]'][value='#{esci.id}']:not([disabled])"
    ensure
      Bullet.enable = previous_bullet
    end

    test 'does not newly assign it, and says so' do
      patch book_path(james_bond_movies), params: { book: { ai_judge_ids: [ esci.id ] } }

      assert_not_includes james_bond_movies.reload.ai_judge_ids, esci.id
      assert_equal "Not assigned: ESCI Judge can't rate on this book's scale (0,1).", flash[:alert]
    end

    test 'says so only once when the book fails to save' do
      previous_bullet = Bullet.enable?
      Bullet.enable = false # the update page's known rated_query_doc_pairs count, see BooksController#update
      patch book_path(james_bond_movies), params: { book: { name: '', ai_judge_ids: [ esci.id ] } }

      assert_response :unprocessable_content
      assert_equal "Not assigned: ESCI Judge can't rate on this book's scale (0,1).", flash[:alert]

      get book_path(james_bond_movies)
      assert_nil flash[:alert]
    ensure
      Bullet.enable = previous_bullet
    end

    test 'checks a newly picked judge against the scale picked in the same save' do
      previous_bullet = Bullet.enable?
      Bullet.enable = false # the update page's known rated_query_doc_pairs count, see BooksController#update
      four_point = Scorer.create!(name: 'Four point', owner: user, scale: [ 0, 1, 2, 3 ])
      unjudged = Book.create!(name: 'Not judged yet', owner: user, scale: [ 0, 1 ]) # judgements would lock its scale

      patch book_path(unjudged), params: { book: { scorer_id: four_point.id, ai_judge_ids: [ esci.id ] } }

      assert_equal [ 0, 1, 2, 3 ], unjudged.reload.scale
      assert_includes unjudged.ai_judge_ids, esci.id
      assert_nil flash[:alert]
    ensure
      Bullet.enable = previous_bullet
    end

    test 'checks a newly picked judge against the scale a judged book keeps, not one it refuses' do
      previous_bullet = Bullet.enable?
      Bullet.enable = false # the update page's known rated_query_doc_pairs count, see BooksController#update
      four_point = Scorer.create!(name: 'Four point', owner: user, scale: [ 0, 1, 2, 3 ])

      patch book_path(james_bond_movies), params: { book: { scorer_id: four_point.id, ai_judge_ids: [ esci.id ] } }

      assert_equal [ 0, 1 ], james_bond_movies.reload.scale # judgements lock it
      assert_not_includes james_bond_movies.ai_judge_ids, esci.id
      assert_equal "Not assigned: ESCI Judge can't rate on this book's scale (0,1).", flash[:alert]
    ensure
      Bullet.enable = previous_bullet
    end
  end

  describe 'escalation to an on-call judge' do
    let(:on_call) { AiJudge.create!(name: 'Night Shift', owner: user, connection: llm_connection(owner: user)) }

    setup do
      login_user_for_integration_test user
      judge_judy.update!(escalates_to: on_call)
    end

    test 'refuses to start an on-call judge by hand' do
      james_bond_movies.ai_judges << on_call

      assert_no_enqueued_jobs(only: RunJudgeJudyJob) do
        patch "/books/#{james_bond_movies.id}/run_judge_judy/#{on_call.id}", params: { number_of_pairs: 1 }
      end

      follow_redirect!
      assert_equal 'AI Judge Night Shift is on call: it only judges pairs Judge Judy escalates to it.', flash[:alert]
    end

    test 'refuses to start an on-call judge that is not assigned to the book' do
      assert_no_enqueued_jobs(only: RunJudgeJudyJob) do
        patch "/books/#{james_bond_movies.id}/run_judge_judy/#{on_call.id}", params: { number_of_pairs: 1 }
      end

      follow_redirect!
      assert_equal 'AI Judge Night Shift is on call: it only judges pairs Judge Judy escalates to it.', flash[:alert]
    end

    test 'refuses to start a judge that is neither assigned nor on call' do
      stranger = AiJudge.create!(name: 'Stranger', owner: user)

      assert_no_enqueued_jobs(only: RunJudgeJudyJob) do
        patch "/books/#{james_bond_movies.id}/run_judge_judy/#{stranger.id}", params: { number_of_pairs: 1 }
      end

      follow_redirect!
      assert_equal 'AI Judge not found.', flash[:alert]
    end

    test 'can cancel an on-call judge that is not assigned to the book' do
      patch "/books/#{james_bond_movies.id}/cancel_judge_judy/#{on_call.id}"

      follow_redirect!
      assert_equal 'AI Judge Night Shift has been cancelled.', flash[:notice]
    end

    test 'judgement stats lists the on-call judge, with no way to start it, and who wakes it' do
      get "/books/#{james_bond_movies.id}/judgement_stats"

      assert_response :success
      rows = css_select('tbody th').index_by { |th| th.text.strip.split("\n").first.strip }
      night_shift = rows.fetch('Night Shift')
      assert_includes night_shift.text, 'On call'
      assert_empty night_shift.css('button')
      assert_includes rows.fetch('Judge Judy').text, 'wakes Night Shift when unsure'
    end

    test 'the book overview shows the on-call judge in Judge Activity, without a run button' do
      get "/books/#{james_bond_movies.id}"

      assert_response :success
      assert_select "#judge-row-#{on_call.id}" do
        assert_select '.badge', text: /On call/
        assert_select 'form', count: 0
      end
      assert_select "#judge-row-#{judge_judy.id}", text: /wakes Night Shift when unsure/
    end

    test 'pages listing several linked judges load the links without an N+1' do
      second = AiJudge.create!(name: 'Second Opinion', owner: user)
      AiJudge.create!(name: 'Day Shift', owner: user, escalates_to: second).tap { |j| james_bond_movies.ai_judges << j }

      get "/books/#{james_bond_movies.id}"
      assert_response :success
      assert_select "#judge-row-#{judge_judy.id}", text: /wakes Night Shift when unsure/

      get "/books/#{james_bond_movies.id}/judgement_stats"
      assert_response :success
      assert_select 'th', text: /wakes Second Opinion when unsure/
    end

    test 'the book settings show who each judge wakes' do
      # Bullet fires on the pre-existing @other_books N+1, not our new query — suppress it.
      Bullet.enable = false
      get "/books/#{james_bond_movies.id}/edit"
      Bullet.enable = true

      assert_response :success
      assert_select 'small', text: /wakes Night Shift when unsure/
      assert_select '.badge', text: /On call/
      assert_select 'small.text-warning-emphasis', count: 0
    end

    test 'the book settings warn when the woken judge cannot rate the book scale' do
      on_call.update!(judge_options: on_call.judge_options.merge(supported_scales: '0,1,2,3')) # book is 0,1
      previous_bullet = Bullet.enable?
      Bullet.enable = false # the pre-existing @other_books N+1, as above

      get "/books/#{james_bond_movies.id}/edit"

      assert_response :success
      assert_select 'small.text-warning-emphasis',
                    text: /but Night Shift won't be woken here: it can't rate this book's scale \(0,1\)/
    ensure
      Bullet.enable = previous_bullet
    end

    test 'the book settings warn when the woken judge has no connection' do
      on_call.update_column(:connection_id, nil) # its connection was destroyed outside the app
      previous_bullet = Bullet.enable?
      Bullet.enable = false # the pre-existing @other_books N+1, as above

      get "/books/#{james_bond_movies.id}/edit"

      assert_response :success
      assert_select 'small.text-warning-emphasis',
                    text: /but Night Shift won't be woken here: it has no connection/
    ensure
      Bullet.enable = previous_bullet
    end
  end

  describe 'judgement stats' do
    before do
      james_bond_movies.query_doc_pairs.each { |query_doc_pair| query_doc_pair.judgements.delete_all }
    end

    test 'shows the distribution of judgement ratings across the book scale' do
      login_user_for_integration_test user

      pairs = james_bond_movies.query_doc_pairs.limit(3).to_a
      pairs[0].judgements.create! rating: 0, user: user
      pairs[1].judgements.create! rating: 1, user: user
      pairs[2].judgements.create! rating: 1, user: user

      get "/books/#{james_bond_movies.id}/judgement_stats"

      assert_response :success
      assert_equal(
        [
          { rating: '0 - Not Relevant', count: 1 },
          { rating: '1 - Relevant', count: 2 }
        ],
        assigns(:rating_distribution_data)
      )
    end

    test 'includes scale values with zero judgements' do
      login_user_for_integration_test user

      get "/books/#{james_bond_movies.id}/judgement_stats"

      assert_response :success
      assert_equal(
        [
          { rating: '0 - Not Relevant', count: 0 },
          { rating: '1 - Relevant', count: 0 }
        ],
        assigns(:rating_distribution_data)
      )
    end

    test 'excludes judgements marked unrateable or judge later' do
      login_user_for_integration_test user

      pairs = james_bond_movies.query_doc_pairs.limit(2).to_a
      pairs[0].judgements.create! rating: 1, user: user
      pairs[1].judgements.new(user: user).mark_unrateable!

      get "/books/#{james_bond_movies.id}/judgement_stats"

      assert_response :success
      assert_equal(
        [
          { rating: '0 - Not Relevant', count: 0 },
          { rating: '1 - Relevant', count: 1 }
        ],
        assigns(:rating_distribution_data)
      )
    end
  end

  describe 'combining books' do
    # rubocop:disable Metrics/AbcSize
    def test_functionality
      # definitly an opportunity for refactoring!

      # get the login page
      # get '/books'
      # assert_equal 302, status
      # follow_redirect!

      login_user_for_integration_test user

      get '/books'
      assert_equal 200, status

      patch "/books/#{book.id}/combine", params: { book_ids: { "#{james_bond_movies.id}": '1' } }
      follow_redirect!
      assert_equal 'Combined 7 query/doc pairs.', flash[:notice]

      book.reload
      assert_equal book.query_doc_pairs.count, james_bond_movies.query_doc_pairs.count + 1
      assert_equal book.judgements.count, james_bond_movies.judgements.count + 1

      patch "/books/#{book.id}/combine",
            params: { book_ids: { "#{james_bond_movies.id}": '1', "#{james_bond_movies.id}": '1' } }
      follow_redirect!
      assert_equal 'Combined 7 query/doc pairs.', flash[:notice]

      book.reload
      assert_equal book.query_doc_pairs.count, james_bond_movies.query_doc_pairs.count + 1
      assert_equal book.judgements.count, james_bond_movies.judgements.count + 1

      patch "/books/#{book.id}/combine", params: { book_ids: { "#{book.id}": '1' } }
      follow_redirect!
      assert_equal 'Combined 8 query/doc pairs.', flash[:notice]

      book.reload
      assert_equal 8, book.query_doc_pairs.count
    end

    # rubocop:enable Metrics/AbcSize
    def test_more
      login_user_for_integration_test user

      assert_equal 1, book.query_doc_pairs.count

      patch "/books/#{book.id}/combine", params: { book_ids: { "#{james_bond_movies.id}": '1' } }
      follow_redirect!
      assert_equal 'Combined 7 query/doc pairs.', flash[:notice]

      assert_equal 8, book.query_doc_pairs.count
    end

    def test_differing_scales_blows_up
      login_user_for_integration_test user

      book_to_merge = Book.new(name: 'Book with a 1,2,3,4 scale', teams: book.teams,
                               scale: [ 1, 2, 3, 4 ])
      book_to_merge.save!

      params = { book_ids: { "#{book_to_merge.id}": '1' } }

      patch "/books/#{book.id}/combine", params: params
      follow_redirect!
      assert_equal "One of the books chosen doesn't have a scale matching [0, 1]", flash[:alert]
    end

    test 'combine rejects an inaccessible source before merging accessible ones' do
      login_user_for_integration_test user
      inaccessible = Book.create!(name: 'Private', scale: book.scale)

      assert_no_enqueued_jobs only: [ UpdateCaseJob, UpdateCaseRatingsJob ] do
        assert_no_difference [ 'QueryDocPair.count', 'Judgement.count' ] do
          patch combine_book_path(book), params: { book_ids: { james_bond_movies.id.to_s => '1', inaccessible.id.to_s => '1' } }
        end
      end
      assert_response :not_found
    end

    test 'combine reports validation failure and does not enqueue the final update' do
      login_user_for_integration_test user
      invalid = james_bond_movies.query_doc_pairs.create!(query_text: 'Later invalid pair', doc_id: 'invalid')
      invalid.update_columns(query_text: '')

      assert_no_enqueued_jobs only: [ UpdateCaseJob, UpdateCaseRatingsJob ] do
        assert_no_difference [ 'QueryDocPair.count', 'Judgement.count' ] do
          patch combine_book_path(book), params: { book_ids: { james_bond_movies.id.to_s => '1' } }
        end
      end
      assert_redirected_to book_path(book)
      assert_match(/Could not merge due to errors:.*Query text/, flash[:alert])
    end
  end

  let(:single_rater_book) { books(:book_of_star_wars_judgements) }
  let(:single_rater_book2) { books(:book_of_comedy_films) }

  describe 'archiving books' do
    let(:doug) { users(:doug) }
    let(:archived_book) { books(:archived_book) }

    test 'successfully archives an active book' do
      login_user_for_integration_test doug

      assert_not james_bond_movies.archived

      patch "/books/#{james_bond_movies.id}/archive"
      follow_redirect!

      assert_equal "Book '#{james_bond_movies.name}' has been archived.", flash[:notice]
      james_bond_movies.reload
      assert james_bond_movies.archived
    end

    test 'successfully unarchives an archived book' do
      login_user_for_integration_test doug

      assert archived_book.archived

      patch "/books/#{archived_book.id}/unarchive"
      follow_redirect!

      assert_equal "Book '#{archived_book.name}' has been unarchived.", flash[:notice]
      archived_book.reload
      assert_not archived_book.archived
    end

    test 'redirects to archived books index after unarchiving' do
      login_user_for_integration_test doug

      patch "/books/#{archived_book.id}/unarchive"

      assert_redirected_to books_path(archived: true)
    end

    test 'book pages flag an archived book in the shared header above the tabs' do
      login_user_for_integration_test doug

      get book_judgements_path(archived_book)

      assert_response :success
      assert_select 'h1', text: /Judgements for\s+Book IamArchivedBook\s+Archived/ do
        assert_select 'i.bi-book'
        assert_select 'span.badge.bg-warning', text: 'Archived'
      end
      assert_select 'ul.nav-underline a[href=?]', judge_overview_book_path(archived_book)
    end

    test 'book pages leave an active book unflagged' do
      login_user_for_integration_test doug

      get judgement_stats_book_path(james_bond_movies)

      assert_response :success
      assert_select 'h1 i.bi-book'
      assert_select 'h1 span.badge', count: 0
    end

    test 'index shows active books by default' do
      login_user_for_integration_test doug

      get '/books'
      assert_equal 200, status

      assert_response :success

      assert_match james_bond_movies.name, response.body
      assert_no_match archived_book.name, response.body
    end

    test 'index shows archived books when requested' do
      login_user_for_integration_test doug

      get '/books', params: { archived: 'true' }

      assert_response :success

      assert_no_match james_bond_movies.name, response.body
      # assert_match archived_book.name, response.body
    end
  end

  describe 'searching the index' do
    let(:doug) { users(:doug) }

    test 'matches by book name' do
      login_user_for_integration_test doug

      get '/books', params: { q: 'james bond' }

      assert_response :success
      assert_match james_bond_movies.name, response.body
    end

    test 'matches by team name without erroring (books.teams is not implicitly joined)' do
      login_user_for_integration_test doug

      get '/books', params: { q: 'a shared team' }

      assert_response :success
      assert_match james_bond_movies.name, response.body
    end

    test 'is case-insensitive' do
      login_user_for_integration_test doug

      get '/books', params: { q: 'JAMES BOND' }

      assert_response :success
      assert_match james_bond_movies.name, response.body
    end

    test 'does not duplicate a book shared with multiple matching teams' do
      login_user_for_integration_test doug

      teams(:case_finder_owned_team).books << james_bond_movies

      get '/books', params: { q: 'team' }

      assert_response :success
      book_ids = assigns(:books).map(&:id)
      assert_equal 1, book_ids.count(james_bond_movies.id)
    end
  end

  describe 'combining books with differing rater strategies' do
    def test_combining_single_rater_strategy_into_multiple_rater_strategy_book_works
      login_user_for_integration_test user

      book_with_multiple_raters = Book.create(name:              'Book with a 1,2,3,4 scale',
                                              teams:             single_rater_book.teams,
                                              scale:             single_rater_book.scale,
                                              scale_with_labels: single_rater_book.scale_with_labels)

      params = { book_ids: { "#{single_rater_book.id}": '1' } }

      patch "/books/#{book_with_multiple_raters.id}/combine", params: params
      follow_redirect!
      assert_nil flash[:alert]
      assert_equal 'Combined 2 query/doc pairs.', flash[:notice]

      assert_equal 2, book_with_multiple_raters.query_doc_pairs.count
      assert_equal 2, book_with_multiple_raters.judgements.count
    end
  end

  describe 'remapping judgement ratings' do
    let(:doug) { users(:doug) }

    test 'remaps matching ratings to new values' do
      login_user_for_integration_test doug

      # james_bond_movies has judgements with ratings 0, 1, 2, 3
      assert_equal [ 0, 1, 2, 3 ], james_bond_movies.judgements.where.not(rating: nil).pluck(:rating).sort.map(&:to_i)

      patch "/books/#{james_bond_movies.id}/remap_judgement_ratings",
            params: { rating_map: { '3.0' => '1', '2.0' => '1', '1.0' => '0', '0.0' => '0' } }

      follow_redirect!
      # 0→0 is a no-op (skipped), so only 3 judgements and 2 case ratings are actually remapped
      assert_equal 'Remapped 3 judgements and 2 case ratings.', flash[:notice]

      james_bond_movies.reload
      # was [0,1,2,3]; 0 stays 0, 1→0, 2→1, 3→1
      assert_equal [ 0, 0, 1, 1 ], james_bond_movies.judgements.where.not(rating: nil).pluck(:rating).sort.map(&:to_i)
    end

    test 'skips entries where old rating equals new rating' do
      login_user_for_integration_test doug

      patch "/books/#{james_bond_movies.id}/remap_judgement_ratings",
            params: { rating_map: { '3.0' => '3', '0.0' => '0' } }

      follow_redirect!
      assert_equal 'No ratings changed.', flash[:notice]
    end

    test 'handles chained remapping without double-updating (3→2, 2→1)' do
      login_user_for_integration_test doug

      # Map 3→2 and 2→1 simultaneously — judgements originally rated 3 must end up at 2, not 1
      patch "/books/#{james_bond_movies.id}/remap_judgement_ratings",
            params: { rating_map: { '3.0' => '2', '2.0' => '1' } }

      follow_redirect!
      james_bond_movies.reload
      ratings = james_bond_movies.judgements.where.not(rating: nil).pluck(:rating).sort.map(&:to_i)

      assert_includes ratings, 2  # originally-3 judgement ended at 2, not 1
      assert_includes ratings, 1  # originally-2 judgements ended at 1
    end

    test 'also remaps ratings in cases associated with the book' do
      login_user_for_integration_test doug

      james_bond_case = cases(:james_bond_case)
      # fixture has case ratings [1, 3, 5]
      assert_equal [ 1, 3, 5 ], james_bond_case.ratings.where.not(rating: nil).pluck(:rating).sort.map(&:to_i)

      patch "/books/#{james_bond_movies.id}/remap_judgement_ratings",
            params: { rating_map: { '3.0' => '1', '2.0' => '1', '1.0' => '0', '0.0' => '0' } }

      follow_redirect!
      james_bond_case.reload
      # ratings 3→1, 1→0; 5 is not in the remap so stays 5
      assert_equal [ 0, 1, 5 ], james_bond_case.ratings.where.not(rating: nil).pluck(:rating).sort.map(&:to_i)
    end

    test 'edit page shows ratings from both judgements and associated cases' do
      login_user_for_integration_test doug

      # Bullet fires on the pre-existing @other_books N+1, not our new query — suppress it.
      Bullet.enable = false
      get "/books/#{james_bond_movies.id}/edit"
      Bullet.enable = true

      # judgements: 0,1,2,3; james_bond_case ratings: 1,3,5 → combined unique sorted: 0,1,2,3,5
      # rating_map[5.0] input only appears if case ratings were included in @current_ratings
      assert_includes response.body, 'name="rating_map[5.0]"'
    end
  end

  describe 'creating and updating books' do
    def test_scorer_id_copies_scale_fields_when_creating_book
      login_user_for_integration_test user

      scorer = user.scorers_involved_with.first

      post '/books', params: {
        book: {
          name:      'Test Book with Scorer',
          scorer_id: scorer.id,
          team_ids:  [ user.teams.first.id ],
        },
      }

      follow_redirect!
      created_book = Book.last

      assert_equal scorer.scale, created_book.scale
      assert_nil created_book.scale_with_labels
    end

    def test_updating_a_book_removes_unchecked_visible_teams
      login_user_for_integration_test user
      team = user.teams.first
      book.teams << team unless book.teams.include?(team)

      patch "/books/#{book.id}", params: {
        book: {
          name:     book.name,
          team_ids: [],
        },
      }

      assert_redirected_to book_path(book)
      assert_not_includes book.reload.team_ids, team.id
    end

    def test_creating_book_requires_a_rating_scale
      login_user_for_integration_test user

      post '/books', params: {
        book: {
          name:     'Book without a rating scale',
          team_ids: [ user.teams.first.id ],
        },
      }

      assert_response :unprocessable_content
      assert_select '#error_explanation', /Scorer must be selected/
      assert_select 'select[name="book[scorer_id]"].is-invalid'
      assert_equal 'Book without a rating scale', assigns(:book).name
      assert_not Book.exists?(name: 'Book without a rating scale')
    end
  end

  describe 'cancelling judge judy' do
    test 'redirects with an error instead of crashing on an unknown ai_judge_id' do
      login_user_for_integration_test user

      patch "/books/#{james_bond_movies.id}/cancel_judge_judy/999999999"

      assert_response :redirect
      follow_redirect!
      assert_equal 'AI Judge not found.', flash[:alert]
    end

    test 'requests cancellation only for the matching book and judge' do
      login_user_for_integration_test user

      other_book  = books(:book_of_comedy_films)
      other_judge = users(:doug)

      matching_job = SolidQueue::Job.create!(
        active_job_id: SecureRandom.uuid,
        class_name:    'RunJudgeJudyJob',
        queue_name:    'default',
        arguments:     {
          'arguments' => [
            { '_aj_globalid' => james_bond_movies.to_global_id.to_s },
            { '_aj_globalid' => judge_judy.to_global_id.to_s },
            nil
          ],
        }
      )
      unrelated_job = SolidQueue::Job.create!(
        active_job_id: SecureRandom.uuid,
        class_name:    'RunJudgeJudyJob',
        queue_name:    'default',
        arguments:     {
          'arguments' => [
            { '_aj_globalid' => other_book.to_global_id.to_s },
            { '_aj_globalid' => other_judge.to_global_id.to_s },
            nil
          ],
        }
      )

      patch "/books/#{james_bond_movies.id}/cancel_judge_judy/#{judge_judy.id}"

      assert_response :redirect
      follow_redirect!
      assert_equal "AI Judge #{judge_judy.name} has been cancelled.", flash[:notice]
      assert matching_job.reload.arguments['quepid_cancelled']
      assert_not unrelated_job.reload.arguments['quepid_cancelled']
      assert SolidQueue::Job.exists?(unrelated_job.id)
    end
  end

  describe 'judge overview' do
    test 'personal progress uses the same rank depth for judged and total pairs' do
      login_user_for_integration_test user
      scoped_book = Book.create!(name: 'Personal depth scope', owner: user, scale: [ 0, 1 ], rank_depth: 1)
      3.times do |index|
        pair = scoped_book.query_doc_pairs.create!(query_text: 'Depth', doc_id: index.to_s, position: index + 1)
        pair.judgements.create!(user: user, rating: 1)
      end

      get judge_overview_book_path(scoped_book)
      assert_response :success
      assert_equal 1, assigns(:user_judgement_count)
      assert_equal 1, assigns(:total_pairs)
      assert_equal 100, assigns(:user_progress_pct)
      assert_equal 3, assigns(:user_total_judgement_count)
      assert_select 'div.display-5.text-success', text: '3'

      scoped_book.update!(rank_depth: nil)
      get judge_overview_book_path(scoped_book)
      assert_equal 3, assigns(:user_judgement_count)
      assert_equal 3, assigns(:total_pairs)
      assert_equal 100, assigns(:user_progress_pct)
    end
  end

  describe 'updating' do
    test "keeps an AI judge's auto_run flag set when the judge stays checked across an unrelated save" do
      login_user_for_integration_test user
      james_bond_movies.books_ai_judges.find_by!(ai_judge: judge_judy).update!(auto_run: true)

      patch "/books/#{james_bond_movies.id}", params: {
        book: {
          name:                  'James Bond Movies (renamed)',
          team_ids:              [],
          ai_judge_ids:          [ judge_judy.id ],
          auto_run_ai_judge_ids: [ judge_judy.id ],
        },
      }

      assert_predicate james_bond_movies.books_ai_judges.find_by(ai_judge: judge_judy), :auto_run?
    end

    test 'turns auto_run off for an AI judge unchecked from auto-run while staying assigned' do
      login_user_for_integration_test user
      james_bond_movies.books_ai_judges.find_by!(ai_judge: judge_judy).update!(auto_run: true)

      patch "/books/#{james_bond_movies.id}", params: {
        book: {
          name:                  james_bond_movies.name,
          team_ids:              [],
          ai_judge_ids:          [ judge_judy.id ],
          auto_run_ai_judge_ids: [],
        },
      }

      books_ai_judge = james_bond_movies.books_ai_judges.find_by(ai_judge: judge_judy)
      assert_not_nil books_ai_judge
      assert_not books_ai_judge.auto_run?
    end

    test 'removes the AI judge assignment entirely when unchecked from ai_judge_ids' do
      login_user_for_integration_test user
      james_bond_movies.books_ai_judges.find_by!(ai_judge: judge_judy).update!(auto_run: true)

      patch "/books/#{james_bond_movies.id}", params: {
        book: {
          name:                  james_bond_movies.name,
          team_ids:              [],
          ai_judge_ids:          [],
          auto_run_ai_judge_ids: [],
        },
      }

      assert_nil james_bond_movies.books_ai_judges.find_by(ai_judge: judge_judy)
    end

    test 'does not crash when ai_judge_ids and auto_run_ai_judge_ids are omitted entirely' do
      login_user_for_integration_test user
      james_bond_movies.books_ai_judges.find_by!(ai_judge: judge_judy).update!(auto_run: true)

      patch "/books/#{james_bond_movies.id}", params: {
        book: {
          name:     james_bond_movies.name,
          team_ids: [],
        },
      }

      assert_response :redirect
      assert_nil james_bond_movies.books_ai_judges.find_by(ai_judge: judge_judy)
    end
  end

  describe 'judge activity' do
    test 'describes the book by its distinct query and query/doc pair counts' do
      login_user_for_integration_test user

      scoped_book = Book.create!(name: 'Counts Book', owner: user, scale: [ 0, 1 ])
      scoped_book.query_doc_pairs.create!(query_text: 'shirts', doc_id: 'd1', position: 1)
      scoped_book.query_doc_pairs.create!(query_text: 'shirts', doc_id: 'd2', position: 2)
      scoped_book.query_doc_pairs.create!(query_text: 'pants', doc_id: 'd3', position: 1)

      get "/books/#{scoped_book.id}"

      assert_response :success
      assert_match 'This book has 2 queries and 3 query/doc pairs.', response.body
    end

    test 'judge_activity renders the same partial content polled as a broadcast fallback' do
      login_user_for_integration_test user
      james_bond_movies.ai_judges << judge_judy unless james_bond_movies.ai_judges.include?(judge_judy)

      get judge_activity_book_path(james_bond_movies)

      assert_response :success
      assert_match "judge-row-#{judge_judy.id}", response.body
      assert_match 'Judge Judy', response.body
    end

    test 'polling judge_activity does not record a book view, while opening the book does' do
      login_user_for_integration_test user

      assert_no_enqueued_jobs only: TrackBookViewedJob do
        get judge_activity_book_path(james_bond_movies)
      end
      assert_response :success

      assert_enqueued_jobs 1, only: TrackBookViewedJob do
        get book_path(james_bond_movies)
      end
    end

    test 'lists assigned AI judge in Judge Activity table even with no judgements' do
      login_user_for_integration_test user
      james_bond_movies.ai_judges << judge_judy unless james_bond_movies.ai_judges.include?(judge_judy)
      james_bond_movies.judgements.where(user: judge_judy).delete_all

      get "/books/#{james_bond_movies.id}"

      assert_response :success
      assert_select "#judge-row-#{judge_judy.id}" do
        assert_select 'button[title=?]', 'Judge documents'
      end
    end

    test 'creating a book persists the auto-run flag on its new assignment' do
      login_user_for_integration_test user
      post books_path, params: {
        book: { name: 'Auto-run new book', scorer_id: communal_scorer.id,
                ai_judge_ids: [ judge_judy.id ], auto_run_ai_judge_ids: [ judge_judy.id ] },
      }
      assert_response :see_other
      created = Book.find_by!(name: 'Auto-run new book')
      assert_predicate created.books_ai_judges.find_by!(user_id: judge_judy.id), :auto_run?
    end

    test 'an omitted auto-run field preserves the retained assignment setting' do
      login_user_for_integration_test user
      james_bond_movies.books_ai_judges.find_by!(user_id: judge_judy.id).update!(auto_run: true)
      patch book_path(james_bond_movies), params: {
        book: { name: james_bond_movies.name, ai_judge_ids: [ judge_judy.id ] },
      }
      assert_response :see_other
      assert_predicate james_bond_movies.books_ai_judges.find_by!(user_id: judge_judy.id), :auto_run?
    end

    test 'poll removes vanished rows and retains viewer-scoped prompt eligibility' do
      login_user_for_integration_test user
      get judge_activity_book_path(james_bond_movies), params: { known_judge_ids: '999999' }
      assert_response :success
      assert_select 'turbo-stream[action="remove"][target="judge-row-999999"]'
    end
  end
end
