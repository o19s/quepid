# frozen_string_literal: true

require 'test_helper'

class AiJudgesControllerTest < ActionDispatch::IntegrationTest
  let(:user) { users(:random) }
  # On a connection: a judge from before connections can't be saved until it is moved onto one.
  let(:ai_judge) { users(:judge_judy).tap { |judge| judge.update_column(:connection_id, connections(:openai).id) } }
  # A judge whose connection was destroyed outside the app (or that never had one): its provider is whatever it was saved with.
  let(:unconnected_judge) { users(:judge_judy).tap { |judge| judge.update_column(:connection_id, nil) } }
  let(:team) { teams(:shared) }
  let(:random_openai) do
    Connection.create!(name: 'Random OpenAI', provider: 'openai', base_url: 'https://api.openai.com',
                       auth_scheme: 'bearer', secret: '1234asdf5678', owner: users(:random))
  end
  let(:random_jev) do
    Connection.create!(name: 'Random Jev', provider: 'typesafe_jev', base_url: 'https://api.typesafe.ai',
                       auth_scheme: 'bearer', secret: 'abc123', owner: users(:random))
  end

  setup do
    login_user_for_integration_test user
  end

  test 'clone opens an unsaved owned configuration with only the originating team' do
    ai_judge.update!(administrator: true, company: 'Do not copy', reset_password_token: 'source-token')
    assert_no_difference 'User.count' do
      get clone_team_ai_judge_url(team_id: team.id, id: ai_judge.id)
    end
    assert_response :success
    assert_select 'form[action=?]', team_ai_judges_path(team)
    assert_select 'input[name="user[name]"][value=?]', "Clone of #{ai_judge.name}"
    # A copy never takes the original's key or connection: the cloner picks one of theirs.
    assert_select 'select[name="user[connection_id]"] option[selected]', count: 0
    assert_includes response.body, 'Connection is required: choose one of your connections for this copy'
    assert_select 'input[name="user[team_ids][]"][checked][value=?]', team.id.to_s
    assert_select '[data-ai-judge-wizard-existing-value="false"]'
    assert_select '[data-ai-judge-wizard-test-url-value*="/new/"]'
  end

  test 'saving a clone creates a distinct requester-owned judge without account state' do
    configuration = { name: "Clone of #{ai_judge.name}", connection_id: random_openai.id,
                      system_prompt: ai_judge.system_prompt, judge_options: ai_judge.judge_options,
                      team_ids: [ team.id ], administrator: true, reset_password_token: 'source-token' }
    original = ai_judge.attributes
    assert_difference 'AiJudge.count' do
      post team_ai_judges_url(team), params: { user: configuration }
    end
    assert_response :see_other
    assert_redirected_to team_url(team)
    cloned = AiJudge.order(:id).last
    assert_equal user, cloned.owner
    assert_equal random_openai, cloned.connection
    assert_equal ai_judge.system_prompt, cloned.system_prompt
    assert_equal ai_judge.judge_options.except(:llm_service_url, :llm_timeout).merge(llm_provider: 'openai'), cloned.judge_options
    assert_equal [ team.id ], cloned.team_ids
    assert_not cloned.administrator?
    assert_nil cloned.reset_password_token
    assert_empty cloned.books
    assert_equal original, ai_judge.reload.attributes
  end

  test 'clone rejects an inaccessible team, private source, and source outside the team' do
    get clone_team_ai_judge_url(team_id: teams(:valid).id, id: ai_judge.id)
    assert_response :not_found
    ai_judge.teams.clear
    get clone_team_ai_judge_url(team_id: team.id, id: ai_judge.id)
    assert_response :not_found
    ai_judge.update!(owner: user)
    get clone_team_ai_judge_url(team_id: team.id, id: ai_judge.id)
    assert_response :not_found
  end

  test 'clone validation failure retains input and the nested create route for retry' do
    assert_no_difference 'User.count' do
      post team_ai_judges_url(team), params: { user: {
        name: 'Retry clone', connection_id: random_openai.id, system_prompt: '', team_ids: [ team.id ]
      } }
    end
    assert_response :unprocessable_content
    assert_select 'form[action=?]', team_ai_judges_path(team)
    assert_select 'input[name="user[name]"][value="Retry clone"]'
    assert_select 'select[name="user[connection_id]"] option[selected][value=?]', random_openai.id.to_s
    assert_select 'input[name="user[team_ids][]"][checked][value=?]', team.id.to_s
  end

  test 'update announces success and returns to the judges index from team context' do
    patch team_ai_judge_url(team, ai_judge), params: { user: { name: 'Updated judge' } }
    assert_response :see_other
    assert_redirected_to ai_judges_url
    assert_equal 'AI Judge was successfully updated.', flash[:notice]
  end

  test 'should get new with the existing provider defaults' do
    get new_team_ai_judge_url(team_id: team.id)
    assert_response :success
    # The provider waits for a connection.
    assert_select '#judge_options_llm_provider option[selected]', count: 0
    # The URL and timeout belong to the connection now.
    assert_select '#judge_options_llm_service_url', count: 0
    assert_select '#judge_options_llm_model[value="gpt-6-luna"]'
    assert_select '#judge_options_llm_timeout', count: 0
    assert_select '#judge_options_llm_api_version[value=""]'
    assert_select 'textarea[name="user[system_prompt]"]', text: LlmProvider::CHAT_SYSTEM_PROMPT
  end

  test 'should get new with a team pre-selected from the team page' do
    get new_ai_judge_url(team_id: team.id)
    assert_response :success
    assert_equal [ team.id ], assigns(:ai_judge).team_ids
    assert_select "input[type=checkbox][value='#{team.id}'][checked]"
  end

  test 'new renders the provider dropdown and presets from the LlmProvider registry' do
    get new_ai_judge_url

    LlmProvider.each do |provider|
      assert_select 'select#judge_options_llm_provider option[value=?]', provider.key, text: provider.label
    end
    form = css_select('[data-controller~="ai-judge-form"]').first
    presets_json = form['data-ai-judge-form-presets-value']

    assert_not_nil presets_json, 'presets were not rendered into the wizard'
    assert_equal LlmProvider.presets.deep_stringify_keys, JSON.parse(presets_json)
  end

  test 'should create ai_judge' do
    assert_difference('User.count') do
      post team_ai_judges_url(team_id: team.id),
           params: { user: {
             name: ai_judge.name, connection_id: random_openai.id, system_prompt: ai_judge.system_prompt
           } }
    end
    assert_redirected_to team_url(id: team.id)
  end

  test 'should create ai_judge with no team (owner-only)' do
    assert_difference('User.count') do
      post ai_judges_url,
           params: { user: {
             name: ai_judge.name, connection_id: random_openai.id, system_prompt: ai_judge.system_prompt
           } }
    end
    new_judge = User.order(:id).last
    assert_equal user, new_judge.owner
    assert_empty new_judge.teams
    assert_redirected_to ai_judge_url(new_judge)
    assert_equal 'AI Judge was successfully created.', flash[:notice]
  end

  test 'should create ai_judge and share it with a team in the same request' do
    assert_difference('User.count') do
      post ai_judges_url,
           params: { user: {
             name: ai_judge.name, connection_id: random_openai.id, system_prompt: ai_judge.system_prompt,
             team_ids: [ team.id ]
           } }
    end
    new_judge = User.order(:id).last
    assert_includes new_judge.teams, team
  end

  test 'should update ai_judge and flash a success notice' do
    patch ai_judge_url(ai_judge),
          params: { user: {
            name: 'Renamed Judge', system_prompt: ai_judge.system_prompt
          } }

    assert_response :see_other
    assert_redirected_to ai_judges_url
    assert_equal 'AI Judge was successfully updated.', flash[:notice]
    assert_equal 'Renamed Judge', ai_judge.reload.name
  end

  test 'a validation failure on update keeps the book context the request arrived with' do
    book = books(:james_bond_movies)

    patch ai_judge_url(ai_judge), params: { book_id: book.id, user: { name: '' } }

    assert_response :unprocessable_content
    assert_select '[data-ai-judge-form-has-scale-value=true]'
  end

  test 'should destroy ai_judge' do
    assert_difference('User.count', -1) do
      delete team_ai_judge_url(team_id: team.id, id: ai_judge.id)
    end

    assert_redirected_to team_url(id: team.id)
  end

  test 'should destroy ai_judge without a team context' do
    assert_difference('User.count', -1) do
      delete ai_judge_url(id: ai_judge.id)
    end

    assert_redirected_to ai_judges_url
  end

  test 'says why a judge with judgements cannot be deleted' do
    ai_judge.update!(owner: user)
    books(:james_bond_movies).query_doc_pairs.first.judgements.create!(user: ai_judge, rating: 1)

    assert_no_difference('User.count') do
      delete ai_judge_url(id: ai_judge.id)
    end

    assert_redirected_to ai_judges_url
    assert_equal 'Could not delete AI Judge Judge Judy: Please reassign ownership of the 1 judgements.', flash[:alert]
  end

  test 'new offers the chat prompt, and ships every stock prompt for the switcher' do
    get new_ai_judge_url

    assert_select 'textarea[name=?]', 'user[system_prompt]', text: /scale of 0 to 3/

    stock = css_select('[data-controller~="ai-judge-form"]').first['data-ai-judge-form-stock-prompts-value']

    assert_not_nil stock, 'stock prompts were not rendered into the wizard'
    assert_equal LlmProvider.stock_system_prompts, JSON.parse(stock)
    assert_select 'input#judge_options_llm_model[value=?]', LlmService::DEFAULT_OPTIONS[:llm_model]
    # The options are edited as fields only; there is no raw JSON to edit them as.
    assert_select 'textarea[name=?]', 'user[options]', count: 0
  end

  test 'update ignores a raw options hash, taking judge options only from the fields' do
    patch ai_judge_url(ai_judge), params: { user: {
      name: 'Renamed', options: { judge_options: { llm_model: 'from-raw-json' }, other: 'kept out' }.to_json
    } }

    assert_response :see_other
    assert_equal 'Renamed', ai_judge.reload.name
    assert_not_equal 'from-raw-json', ai_judge.reload.judge_options[:llm_model]
    assert_nil ai_judge.options['other']
  end

  test 'new offers a provider own option as a field, inert until that provider is chosen' do
    get new_ai_judge_url

    assert_select '.provider-option-field[data-provider=?]', 'typesafe_jev' do
      assert_select 'input#judge_options_jev_min_confidence[type=number][min=?][max=?][step=?]', '0', '1', '0.1'
    end
  end

  test 'a provider own option is stored in the judge options json, with no new column' do
    post ai_judges_url,
         params: { user: {
           name:          'Picky Jev',
           connection_id: random_jev.id,
           system_prompt: 'Judge this',
           judge_options: { llm_provider: 'typesafe_jev', jev_min_confidence: '0.4' },
         } }

    judge = AiJudge.order(:id).last

    assert_equal '0.4', judge.judge_options[:jev_min_confidence]
    assert_equal '0.4', judge.options.dig('judge_options', 'jev_min_confidence')
  end

  test 'new offers the include images switch, on' do
    get new_ai_judge_url

    assert_select 'input#judge_options_llm_include_images[type=checkbox][role=switch][checked]'
    assert_select 'input[type=hidden][name=?][value=?]', 'user[judge_options][llm_include_images]', 'false'
  end

  test 'edit shows the include images switch on for a judge saved before it existed' do
    assert_nil ai_judge.judge_options[:llm_include_images]

    get edit_ai_judge_url(ai_judge)

    assert_select 'input#judge_options_llm_include_images[checked]'
  end

  test 'turning include images off is stored with the judge' do
    patch ai_judge_url(ai_judge),
          params: { user: { judge_options: { llm_provider: 'ollama', llm_include_images: 'false' } } }

    assert_equal 'false', ai_judge.reload.judge_options[:llm_include_images]
  end

  test 'edit shows the include images switch off for a judge that turned it off' do
    ai_judge.update!(judge_options: ai_judge.judge_options.merge(llm_include_images: 'false'))

    get edit_ai_judge_url(ai_judge)

    assert_select 'input#judge_options_llm_include_images'
    assert_select 'input#judge_options_llm_include_images[checked]', count: 0
  end

  describe 'images on Jev and the Advanced section (ADR 0009)' do
    let(:jev_judge) do
      AiJudge.create!(name: 'Jev Judge', system_prompt: 'Judge it.', owner: user, connection: random_jev,
                      judge_options: { llm_provider: 'typesafe_jev' })
    end
    let(:openai_judge) do
      AiJudge.create!(name: 'OpenAI Judge', system_prompt: 'Judge it.', owner: user, connection: random_openai,
                      judge_options: { llm_provider: 'openai' })
    end

    test 'a Jev judge that never chose gets the switch enabled and off' do
      get edit_ai_judge_url(jev_judge)

      assert_select 'input#judge_options_llm_include_images'
      assert_select 'input#judge_options_llm_include_images[disabled]', count: 0
      assert_select 'input#judge_options_llm_include_images[checked]', count: 0
    end

    test "a Jev judge's own switch never sets the preference other providers take" do
      [ nil, 'false', 'true' ].each do |setting|
        jev_judge.update!(judge_options: jev_judge.judge_options.merge(llm_include_images: setting))
        get edit_ai_judge_url(jev_judge)

        assert_select %(input#judge_options_llm_include_images[data-wanted="true"]), { count: 1 }, setting.inspect
      end
    end

    test 'a Jev judge gets a closed Advanced section with base64 fixed and its own bounds' do
      get edit_ai_judge_url(jev_judge)

      assert_select '[data-ai-judge-form-target="advanced"]:not([style*="display:none"])'
      assert_select '#ai-judge-advanced.collapse:not(.show)'
      assert_select 'select#judge_options_llm_image_type[disabled] option', count: 1, text: 'Base64'
      assert_select 'input[type=hidden][name=?][value=?]', 'user[judge_options][llm_image_type]', 'base64'
      assert_select 'input#judge_options_llm_image_dimensions[type=number][min=?][max=?][step=?][placeholder=?]', '280', '1568', '1', '300'
      assert_includes response.body, 'Blank uses the recommended 300 px.'
      assert_select 'input#judge_options_llm_image_timeout[type=number][min=?][max=?][step=?][placeholder=?][disabled]', '0.1', '60', '0.1', '0.3'
    end

    test 'an OpenAI judge can pick URL or base64' do
      get edit_ai_judge_url(openai_judge)

      assert_select 'select#judge_options_llm_image_type option', count: 2
      assert_select 'select#judge_options_llm_image_type option[selected][value=?]', 'url'
    end

    test 'Advanced settings holds the model, API version and scale limits, for any provider' do
      get edit_ai_judge_url(openai_judge)

      assert_select '#ai-judge-advanced.collapse:not(.show)' do
        assert_select '#judge_options_llm_model'
        assert_select '#judge_options_llm_api_version'
        assert_select '#judge_options_supported_scales'
      end
      assert_select '#judge_options_llm_model', count: 1
    end

    test 'an image timeout out of range is refused, with Advanced settings open' do
      patch ai_judge_url(jev_judge), params: { user: { judge_options: {
        llm_provider: 'typesafe_jev', llm_include_images: 'true', llm_image_type: 'base64', llm_image_timeout: '90'
      } } }

      assert_response :unprocessable_content
      assert_includes response.body, 'Image timeout must be a number of seconds between 0.1 and 60'
      assert_select '#ai-judge-advanced.collapse.show'
    end

    test 'a bad scale limit reopens Advanced settings with the error' do
      patch ai_judge_url(openai_judge), params: { user: { judge_options: { llm_provider: 'openai', supported_scales: '0,x' } } }

      assert_response :unprocessable_content
      assert_includes response.body, 'Limit to scales must be whole numbers'
      assert_select '#ai-judge-advanced.collapse.show'
    end

    test 'a new judge with no connection yet shows no Advanced section' do
      get new_ai_judge_url

      assert_select '[data-ai-judge-form-target="advanced"][style*="display:none"]'
    end

    test 'the image settings are stored with the judge' do
      patch ai_judge_url(jev_judge), params: { user: { judge_options: {
        llm_provider: 'typesafe_jev', llm_include_images: 'true', llm_image_type: 'base64', llm_image_dimensions: '400'
      } } }

      assert_response :see_other
      assert_equal({ llm_provider: 'typesafe_jev', llm_include_images: 'true', llm_image_type: 'base64', llm_image_dimensions: '400' },
                   jev_judge.reload.judge_options)
    end

    test 'dimensions outside the provider bounds are refused, with the Advanced section open' do
      patch ai_judge_url(jev_judge), params: { user: { judge_options: {
        llm_provider: 'typesafe_jev', llm_include_images: 'true', llm_image_type: 'base64', llm_image_dimensions: '279'
      } } }

      assert_response :unprocessable_content
      assert_includes response.body, 'Image dimensions must be a whole number between 280 and 1568 px for TypeSafe Jev'
      assert_select '#ai-judge-advanced.collapse.show'
      assert_nil jev_judge.reload.judge_options[:llm_image_dimensions]
    end
  end

  test 'edit shows the include images switch disabled for a provider that cannot take images' do
    unconnected_judge.update!(judge_options: { llm_provider: 'ollama', llm_include_images: 'true' })

    get edit_ai_judge_url(unconnected_judge)

    assert_select 'input#judge_options_llm_include_images[disabled]'
    assert_select 'input#judge_options_llm_include_images[checked]', count: 0
    # the judge's own choice still posts, kept for a provider that can
    assert_select 'input[type=hidden][name=?][value=?]', 'user[judge_options][llm_include_images]', 'true'
    # the "doesn't support images" explanation lives in Model Configuration
    # now (LlmProvider#to_preset[:help]), populated client-side from the
    # presets JSON rather than server-rendered inline under the switch.
    presets = JSON.parse(css_select('[data-controller~="ai-judge-form"]').first['data-ai-judge-form-presets-value'])
    assert_includes presets.dig('ollama', 'help'), "doesn't support images"
  end

  test 'new shows the include images switch enabled for the default provider' do
    get new_ai_judge_url

    assert_select 'input#judge_options_llm_include_images[disabled]', count: 0
    presets = JSON.parse(css_select('[data-controller~="ai-judge-form"]').first['data-ai-judge-form-presets-value'])
    assert_includes presets.dig('openai', 'help'), 'Attached as an image URL'
  end

  test 'edit renders the provider dropdown for judge_options saved before llm_provider existed' do
    assert_nil ai_judge.judge_options[:llm_provider], "fixture shouldn't carry llm_provider, to match a pre-existing judge"

    get edit_ai_judge_url(ai_judge)

    assert_response :success
    assert_select 'select#judge_options_llm_provider'
  end

  test 'saves a judge pointed at a provider that is available' do
    assert_difference('User.count', 1) do
      post ai_judges_url,
           params: { user: {
             name:          'Jev Judge',
             connection_id: random_jev.id,
             system_prompt: 'Judge this',
             judge_options: { llm_provider: 'typesafe_jev' },
           } }
    end

    assert_redirected_to ai_judge_url(AiJudge.order(:id).last)
    assert_equal 'typesafe_jev', AiJudge.order(:id).last.judge_options[:llm_provider]
  end

  test 'provider selection and presets share the registry' do
    get new_ai_judge_url
    LlmProvider.each do |provider|
      assert_select 'select#judge_options_llm_provider option[value=?]', provider.key, text: provider.label
      assert_select 'template[data-provider=?]', provider.key
    end
  end

  test 'provider help preserves formatting and links while removing unsafe markup' do
    provider = LlmProvider.find('openai')
    provider.help_html = <<~HTML
      <strong onclick="alert(1)">Provider</strong><br><b>URL:</b><code>example</code>
      <a href="https://example.com/help" target="_blank" rel="noopener">Help</a>
      <a href="javascript:alert(1)">Unsafe link</a><img src="x" onerror="alert(1)">
    HTML

    template = File.readlines(Rails.root.join('app/views/ai_judges/_provider_options.html.erb')).find do |line|
      line.include?('entry.help_html')
    end
    html = ApplicationController.render(inline: template, locals: { entry: provider })

    assert_select Nokogiri::HTML5.fragment(html), 'template[data-provider="openai"]' do
      assert_select 'strong', text: 'Provider'
      assert_select 'br', count: 1
      assert_select 'b', text: 'URL:'
      assert_select 'code', text: 'example'
      assert_select 'a[href="https://example.com/help"][target="_blank"][rel="noopener"]', text: 'Help'
      assert_select 'a:not([href])', text: 'Unsafe link'
      assert_select 'img, [onclick], [onerror]', count: 0
    end
  end

  test 'a saved Jev judge renders a disabled preview without an accessible scale' do
    unconnected_judge.update!(judge_options: { llm_provider: 'typesafe_jev' })
    get edit_ai_judge_url(unconnected_judge)
    assert_response :success
    assert_select '[data-ai-judge-wizard-target=runPromptButton][disabled]'
    assert_select '[data-ai-judge-form-target=needsScaleNotice]:not([style*="display:none"])', text: /Judgement Stats/
    # Jev takes images now, opt-in (ADR 0009).
    assert_select '#judge_options_llm_include_images:not([disabled]):not([checked])'
  end

  describe 'edit, as the page to refine a prompt on' do
    let(:book) { books(:james_bond_movies) }

    # Whether the "written for another provider" warning shows is computed
    # client-side (AiJudgeFormController#describePromptField) from data this
    # page renders - the warning's own markup always starts display:none, so
    # a non-JS integration test can't see it toggle. Covered at the unit
    # level instead (test/javascript/controllers/ai_judge_form_controller.test.js).

    test 'shows the book scale as the criteria a typed model will be sent' do
      unconnected_judge.update!(judge_options: { llm_provider: 'typesafe_jev' })

      get edit_ai_judge_url(unconnected_judge, book_id: book.id)

      assert_response :success
      assert_select '[data-ai-judge-form-target=criteriaTable]:not([style*="display:none"])',
                    text: /Criteria sent with the question/
      assert_select '[data-ai-judge-form-target=criteriaTable] td', text: /Not Relevant/
      assert_select '[data-ai-judge-form-target=criteriaTable] td', text: /level 1 . rating 1/
    end

    test 'shows a chat judge the scale as the prose its prompt will carry' do
      get edit_ai_judge_url(ai_judge, book_id: book.id)

      assert_response :success
      assert_select '[data-ai-judge-form-target=criteriaProse]:not([style*="display:none"])',
                    text: /Rating scale added to the prompt/
      assert_select '[data-ai-judge-form-target=criteriaProse] p', text: /0 \(labeled "Not Relevant"\)/
    end

    test 'a judge that needs a book cannot be run without one, and offers a scale picker instead' do
      unconnected_judge.update!(judge_options: { llm_provider: 'typesafe_jev' })

      get edit_ai_judge_url(unconnected_judge)

      assert_response :success
      assert_select '[data-ai-judge-wizard-target=runPromptButton][disabled]'
      assert_select '[data-ai-judge-form-target=needsScaleNotice]:not([style*="display:none"])'
      # a plain select navigated via each option's own data-url, not a <form> -
      # this whole partial already renders inside the page's outer judge-save
      # form_with, and a nested <form> here would silently submit THAT one
      # instead (see the view's comment).
      assert_select '#test-and-refine form', count: 0
      assert_select '[data-ai-judge-wizard-target=scalePicker] option[data-url*="scorer_id="]', minimum: 1
      # Each scale the frame loads carries the URL Run Prompt then tests against.
      assert_select '[data-ai-judge-wizard-target=scaleState][data-test-url*="test_prompt"]'
    end

    test 'the scale picker is deduplicated across every scorer the user has access to' do
      # fixtures random_scorer/random_scorer_1/random_scorer_2/case_default_scorer
      # all give user the same [1, 2, 3, 4] scale - a single option proves the
      # picker is unique, not one entry per scorer that shares it.
      ai_judge.update!(judge_options: { llm_provider: 'typesafe_jev' })

      get edit_ai_judge_url(ai_judge)

      options = css_select('[data-ai-judge-wizard-target=scalePicker] option').map(&:text)
      assert_equal(1, options.count { |text| text.include?('1,2,3,4') })
    end

    test 'a judge that needs a book can be run once it has one' do
      ai_judge.update!(judge_options: { llm_provider: 'typesafe_jev' })

      get edit_ai_judge_url(ai_judge, book_id: book.id)

      assert_response :success
      assert_select '[data-ai-judge-wizard-target=runPromptButton][disabled]', count: 0
      assert_select '[data-ai-judge-form-target=needsScaleNotice][style*="display:none"]'
    end

    test 'a judge that needs a book can also be run against a scorer picked without one' do
      unconnected_judge.update!(judge_options: { llm_provider: 'typesafe_jev' })
      scorer = scorers(:random_scorer)

      get edit_ai_judge_url(unconnected_judge, scorer_id: scorer.id)

      assert_response :success
      assert_select '[data-ai-judge-wizard-target=runPromptButton][disabled]', count: 0
      assert_select '[data-ai-judge-form-target=needsScaleNotice][style*="display:none"]'
      # Unlike the book case, the picker stays, so the user can switch to a different scorer.
      assert_select '[data-ai-judge-wizard-target=scalePicker]'
      assert_select '[data-ai-judge-form-target=criteriaTable]', text: /#{Regexp.escape(scorer.name)}/
    end

    test 'offers a chat judge without a book a scale to test with, without requiring one' do
      get edit_ai_judge_url(ai_judge)

      assert_response :success
      assert_select 'label[for=ai-judge-scale-picker]', text: 'Rating scale to test with'
      assert_select '[data-ai-judge-wizard-target=scalePicker] option[data-url*="scorer_id="]', minimum: 1
      assert_select '[data-ai-judge-form-target=needsScaleNotice][style*="display:none"]'
      assert_select '[data-ai-judge-wizard-target=runPromptButton][disabled]', count: 0
    end

    test 'offers no scale picker when the scale comes from a book' do
      get edit_ai_judge_url(ai_judge, book_id: book.id)

      assert_response :success
      assert_select '[data-ai-judge-wizard-target=scalePicker]', count: 0
    end

    test 'shows no criteria when there is no book to take them from' do
      get edit_ai_judge_url(ai_judge)

      assert_response :success
      assert_select '[data-ai-judge-form-target=criteriaTable]', count: 0
    end
  end

  describe 'index' do
    it 'lists AI judges the user owns or shares a team with' do
      owned_judge = AiJudge.create!(name: 'My Judge', owner: user)

      get ai_judges_url

      assert_response :success
      assert_includes assigns(:ai_judges), owned_judge
      assert_includes assigns(:ai_judges), ai_judge
    end

    it 'excludes AI judges owned by, or only shared with, someone else' do
      other_user = users(:doug)
      private_judge = AiJudge.create!(name: 'Not Mine', owner: other_user)

      get ai_judges_url

      assert_not_includes assigns(:ai_judges), private_judge
    end

    it 'flags a judge without a connection, linking to where to choose one' do
      unconnected_judge

      get ai_judges_url

      assert_select 'a.badge[href=?]', edit_ai_judge_path(unconnected_judge), text: /No connection/
    end

    it 'does not flag a judge on a connection' do
      ai_judge

      get ai_judges_url

      assert_select '.badge', text: /No connection/, count: 0
    end
  end

  describe 'escalation' do
    let(:sleeper) { AiJudge.create!(name: 'Sleeper', owner: user) }

    it 'offers the judges the user can see, but not the judge itself' do
      sleeper
      private_judge = AiJudge.create!(name: 'Not Mine', owner: users(:doug))

      get edit_ai_judge_url(ai_judge)

      assert_select 'select#user_escalates_to_id option[value=?]', sleeper.id.to_s, text: 'Sleeper'
      assert_select 'select#user_escalates_to_id option[value=?]', ai_judge.id.to_s, count: 0
      assert_select 'select#user_escalates_to_id option[value=?]', private_judge.id.to_s, count: 0
    end

    it 'saves the judge to wake, and shows that judge as on call' do
      patch ai_judge_url(ai_judge), params: { user: { escalates_to_id: sleeper.id, team_ids: [ team.id ] } }

      assert_redirected_to ai_judges_url
      assert_equal sleeper, ai_judge.reload.escalates_to

      get edit_ai_judge_url(sleeper)
      assert_select '#on-call-notice', text: /On call\s+for Judge Judy/

      get ai_judges_url
      assert_select 'td', text: /wakes Sleeper/
      assert_select '.badge', text: /On call/
    end

    it 'explains when a pair is handed on, including the confidence floor' do
      get edit_ai_judge_url(ai_judge)

      assert_select '#escalation-help li', 4
      assert_select '#escalation-help li', text: /Minimum Confidence/
    end

    it 'clears the judge to wake when Nobody is picked' do
      ai_judge.update!(escalates_to: sleeper)

      patch ai_judge_url(ai_judge), params: { user: { escalates_to_id: '' } }

      assert_nil ai_judge.reload.escalates_to_id
    end

    it 'refuses a judge the user cannot see' do
      private_judge = AiJudge.create!(name: 'Not Mine', owner: users(:doug))

      patch ai_judge_url(ai_judge), params: { user: { escalates_to_id: private_judge.id } }

      assert_response :unprocessable_content
      assert_nil ai_judge.reload.escalates_to_id
      assert_select 'li', text: /is not an AI judge you can use/
    end

    it 'keeps a target the user cannot see when saving something else' do
      private_judge = AiJudge.create!(name: 'Not Mine', owner: users(:doug))
      ai_judge.update!(escalates_to: private_judge)

      get edit_ai_judge_url(ai_judge)
      assert_select 'select#user_escalates_to_id option[selected][value=?]', private_judge.id.to_s

      patch ai_judge_url(ai_judge), params: { user: { name: 'Renamed', escalates_to_id: private_judge.id } }

      assert_redirected_to ai_judges_url
      assert_equal private_judge, ai_judge.reload.escalates_to
    end

    it 'refuses a loop' do
      sleeper.update!(escalates_to: ai_judge)

      patch ai_judge_url(ai_judge), params: { user: { escalates_to_id: sleeper.id, team_ids: [ team.id ] } }

      assert_response :unprocessable_content
      assert_nil ai_judge.reload.escalates_to_id
    end
  end

  describe 'access control' do
    it 'cannot edit an AI judge owned by, and not shared with, another user' do
      other_user = users(:doug)
      private_judge = AiJudge.create!(name: 'Not Mine', owner: other_user)

      get edit_ai_judge_url(private_judge)

      assert_response :not_found
    end
  end

  describe 'connections' do
    test 'a new judge needs a connection' do
      assert_no_difference 'AiJudge.count' do
        post ai_judges_url, params: { user: { name: 'No connection', system_prompt: 'Judge it.' } }
      end
      assert_response :unprocessable_content
      assert_includes response.body, 'Connection is required'
    end

    test 'a new judge cannot use a connection that is not yours' do
      assert_no_difference 'AiJudge.count' do
        post ai_judges_url, params: { user: { name: 'Borrowed', system_prompt: 'Judge it.', connection_id: connections(:openai).id } }
      end
      assert_response :unprocessable_content
      assert_includes response.body, 'Connection isn&#39;t one you can use'
    end

    test 'the form offers your connections that can judge, not ones you cannot see' do
      random_openai
      get new_ai_judge_url

      assert_select 'select[name="user[connection_id]"]' do
        assert_select 'option[value=?][data-provider="openai"]', random_openai.id.to_s
        assert_select 'option[value=?]', connections(:openai).id.to_s, count: 0
      end
    end

    test 'a judge with no connection hides its provider field, and cannot be saved until it is on one' do
      get edit_ai_judge_url(unconnected_judge)
      assert_select '.row.d-none #judge_options_llm_provider'
      assert_select '#llm_provider_help', count: 0

      patch ai_judge_url(unconnected_judge), params: { user: { name: 'Still own', judge_options: { llm_service_url: 'https://api.openai.com', llm_model: 'gpt-4o' } } }
      assert_response :unprocessable_content
      assert_includes response.body, 'is required: choose a connection first'
      assert_not_equal 'Still own', unconnected_judge.reload.name
    end

    test 'a judge with no connection offers no manual migration to one' do
      get edit_ai_judge_url(unconnected_judge)

      assert_select 'a', text: 'Migrate to connection', count: 0
    end

    test 'the manual connection migration route is removed' do
      assert_raises(ActionController::RoutingError) do
        Rails.application.routes.recognize_path("/ai_judges/#{unconnected_judge.id}/migrate_connection", method: :post)
      end
    end

    test 'a judge on a connection shows its provider read-only, without the deprecation note' do
      get edit_ai_judge_url(ai_judge)

      assert_select '.row:not(.d-none) #judge_options_llm_provider[aria-readonly=true]'
      assert_select '#llm_provider_help', count: 0
    end

    test 'a new judge has no provider until a connection is chosen' do
      get new_ai_judge_url

      assert_select '#judge_options_llm_provider option:first-child[value=""]', text: 'Choose a connection first'
      assert_select '#judge_options_llm_provider option[selected]', count: 0
      assert_select '.row.d-none #judge_options_llm_provider'
    end
  end
end
