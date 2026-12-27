# frozen_string_literal: true

require 'test_helper'

class MapperWizardServiceTest < ActiveSupport::TestCase
  test 'provider authentication errors retain generation and refinement failure contracts' do
    stub_request(:post, 'https://api.openai.com/v1/responses')
      .to_return(status: 401, headers: { 'Content-Type' => 'application/json' }, body: {
        error: { message: 'Invalid API key', type: 'invalid_request_error', code: 'invalid_api_key' },
      }.to_json)
    service = MapperWizardService.new(api_key: 'invalid-key')

    generated = service.generate_mappers('<main>Results</main>')
    assert_not generated[:success]
    assert_equal 'AI generation failed: Invalid API key', generated[:error]

    refined = service.refine_mapper(
      mapper_type:  'docsMapper',
      current_code: 'docsMapper = function(data) { return []; }',
      feedback:     'Extract the results',
      html_content: '<main>Results</main>'
    )
    assert_not refined[:success]
    assert_equal 'AI refinement failed: Invalid API key', refined[:error]
    assert_requested(:post, 'https://api.openai.com/v1/responses', times: 2)
  end

  test 'generation and refinement ask for the default OpenAI model, not a pinned one' do
    requested_models = []
    mapper = "```javascript\ndocsMapper = function(data) { return []; }\n```"
    stub_request(:post, 'https://api.openai.com/v1/responses')
      .with do |request|
        requested_models << JSON.parse(request.body)['model']
        true
      end
      .to_return(status: 200, headers: { 'Content-Type' => 'application/json' }, body: {
        id: 'resp_model', object: 'response', status: 'completed', model: LlmProvider.find('openai').default_model,
        output: [ { type: 'message', role: 'assistant', content: [ { type: 'output_text', text: mapper } ] } ],
        usage: { input_tokens: 1, output_tokens: 1, total_tokens: 2 }
      }.to_json)
    service = MapperWizardService.new(api_key: 'test-key')

    generated = service.generate_mappers('<main>Results</main>')
    refined = service.refine_mapper(mapper_type: 'docsMapper', current_code: 'old()', feedback: 'fix',
                                    html_content: '<main>Results</main>')

    assert generated[:success], "Generation failed: #{generated[:error]}"
    assert refined[:success], "Refinement failed: #{refined[:error]}"
    assert_equal [ LlmProvider.find('openai').default_model ] * 2, requested_models
  end

  test 'a Responses API answer without code retains extraction errors' do
    stub_request(:post, 'https://api.openai.com/v1/responses')
      .to_return(status: 200, headers: { 'Content-Type' => 'application/json' }, body: {
        id:     'resp_no_code',
        model:  'gpt-4o',
        output: [ { type: 'message', role: 'assistant', content: [ { type: 'output_text', text: 'No code available' } ] } ],
      }.to_json)
    service = MapperWizardService.new(api_key: 'test-key')

    generated = service.generate_mappers('<main>Results</main>')
    assert_not generated[:success]
    assert_equal 'No JavaScript code found in response', generated[:error]

    refined = service.refine_mapper(
      mapper_type:  'docsMapper',
      current_code: 'docsMapper = function(data) { return []; }',
      feedback:     'Extract the results',
      html_content: '<main>Results</main>'
    )
    assert_not refined[:success]
    assert_equal 'Could not extract improved code from AI response', refined[:error]
  end

  test 'mapper samples discard boilerplate, preserve structured scripts and JSON, and report truncation' do
    service = MapperWizardService.new(api_key: 'test-key')
    html = "<style>#{'x' * 60_000}</style>" \
           '<script>noise</script><!-- noise --><svg>noise</svg><noscript>noise</noscript><script TYPE = "application/ld+json">{"title":"Structured result"}</script><main>Search results</main>'
    sample = service.send(:strip_boilerplate, html)
    assert_includes sample, 'Structured result'
    assert_includes sample, 'Search results'
    assert_not_includes sample, 'noise'
    assert_not_includes sample, '<style>'
    json = '{"results":[{"html":"<script>useful</script>"}]}'
    assert_equal json, service.send(:strip_boilerplate, json)

    prompts = []
    content = "```javascript\nnumberOfResultsMapper = function(data) { return 1; }\n```\n```javascript\ndocsMapper = function(data) { return []; }\n```"
    stub_request(:post, 'https://api.openai.com/v1/responses')
      .with do |request|
        prompts << request.body
        true
      end
      .to_return(status: 200, headers: { 'Content-Type' => 'application/json' }, body: {
        id: 'test', object: 'response', status: 'completed', model: 'gpt-4o',
        output: [ { type: 'message', role: 'assistant', content: [ { type: 'output_text', text: content } ] } ],
        usage: { input_tokens: 1, output_tokens: 1, total_tokens: 2 }
      }.to_json)

    result = service.generate_mappers(html)
    assert result[:success], "Mapper failed: #{result[:error]}"
    assert_not result[:truncated]
    assert_equal html.length, result[:original_length]
    assert_equal sample.length, result[:sent_length]
    assert_includes prompts.last, 'Search results'

    long_html = "<main>#{'Result ' * 10_000}</main>"
    result = service.generate_mappers(long_html)
    assert result[:success], "Mapper failed: #{result[:error]}"
    assert result[:truncated]
    assert_equal 50_000, result[:sent_length]

    result = service.refine_mapper(mapper_type: 'docsMapper', current_code: 'old()', feedback: 'fix', html_content: long_html)
    assert result[:success], "Mapper failed: #{result[:error]}"
    assert result[:truncated]
    assert_equal 30_000, result[:sent_length]
  end

  test 'fetch_html returns error for blank URL' do
    service = MapperWizardService.new
    result = service.fetch_html('')

    assert_not result[:success]
    assert_equal 'URL is required', result[:error]
  end

  test 'fetch_html returns error for nil URL' do
    service = MapperWizardService.new
    result = service.fetch_html(nil)

    assert_not result[:success]
    assert_equal 'URL is required', result[:error]
  end

  test 'fetch_html returns error for invalid URL format' do
    service = MapperWizardService.new
    result = service.fetch_html('not-a-url')

    assert_not result[:success]
    assert_equal 'Invalid URL format', result[:error]
  end

  test 'fetch_html returns error for URL without protocol' do
    service = MapperWizardService.new
    result = service.fetch_html('example.com/search')

    assert_not result[:success]
    assert_equal 'Invalid URL format', result[:error]
  end

  # NOTE: Tests that require mocking DownloadPage are skipped since we don't have
  # a mocking library configured. The fetch_html method is tested through
  # integration tests and via the DownloadPage tool tests.

  test 'fetch_html accepts http_method parameter for GET' do
    stub_request(:get, 'https://example.com/search')
      .to_return(status: 200, body: '<html>GET response</html>')

    service = MapperWizardService.new
    result = service.fetch_html('https://example.com/search', http_method: 'GET')

    assert result[:success]
    assert_predicate result[:html], :present?
  end

  test 'fetch_html accepts http_method parameter for POST with request_body' do
    stub_request(:post, 'https://example.com/search')
      .with(body: '{"query": "test"}')
      .to_return(status: 200, body: '{"results": []}')

    service = MapperWizardService.new
    result = service.fetch_html(
      'https://example.com/search',
      http_method:  'POST',
      request_body: '{"query": "test"}'
    )

    assert result[:success]
    assert_equal '{"results": []}', result[:html]
  end

  test 'fetch_html defaults to GET when http_method not specified' do
    stub_request(:get, 'https://example.com/search')
      .to_return(status: 200, body: '<html>default GET</html>')

    service = MapperWizardService.new
    result = service.fetch_html('https://example.com/search')

    assert result[:success]
    assert_predicate result[:html], :present?
  end

  test 'fetch_html POST handles connection errors' do
    stub_request(:post, 'https://example.com/search')
      .to_raise(Faraday::ConnectionFailed.new('Connection refused'))

    service = MapperWizardService.new
    result = service.fetch_html('https://example.com/search', http_method: 'POST')

    assert_not result[:success]
    assert_includes result[:error], 'Connection failed'
  end

  test 'fetch_html POST handles timeout errors' do
    stub_request(:post, 'https://example.com/search')
      .to_raise(Faraday::TimeoutError)

    service = MapperWizardService.new
    result = service.fetch_html('https://example.com/search', http_method: 'POST')

    assert_not result[:success]
    assert_equal 'Request timed out', result[:error]
  end

  test 'test_mapper returns error for blank code' do
    service = MapperWizardService.new
    result = service.test_mapper(
      mapper_type:  'numberOfResultsMapper',
      code:         '',
      html_content: '<html>test</html>'
    )

    assert_not result[:success]
    assert_equal 'Code is required', result[:error]
  end

  test 'test_mapper returns error for blank HTML content' do
    service = MapperWizardService.new
    result = service.test_mapper(
      mapper_type:  'numberOfResultsMapper',
      code:         'numberOfResultsMapper = function(data) { return 0; }',
      html_content: ''
    )

    assert_not result[:success]
    assert_equal 'HTML content is required', result[:error]
  end

  test 'test_mapper returns error for invalid mapper type' do
    service = MapperWizardService.new
    result = service.test_mapper(
      mapper_type:  'invalidMapper',
      code:         'someCode = function(data) { return 0; }',
      html_content: '<html>test</html>'
    )

    assert_not result[:success]
    assert_equal 'Invalid mapper type', result[:error]
  end

  test 'test_mapper executes numberOfResultsMapper successfully' do
    service = MapperWizardService.new

    code = 'numberOfResultsMapper = function(data) { return 42; }'
    result = service.test_mapper(
      mapper_type:  'numberOfResultsMapper',
      code:         code,
      html_content: '<html>test</html>'
    )

    assert result[:success]
    assert_equal 42, result[:result]
  end

  test 'test_mapper executes docsMapper successfully' do
    service = MapperWizardService.new

    code = 'docsMapper = function(data) { return [{id: "1", title: "Test"}]; }'
    result = service.test_mapper(
      mapper_type:  'docsMapper',
      code:         code,
      html_content: '<html>test</html>'
    )

    assert result[:success]
    assert_equal 1, result[:result].length
    assert_equal '1', result[:result][0]['id']
    assert_equal 'Test', result[:result][0]['title']
  end

  test 'test_mapper handles JavaScript syntax errors' do
    service = MapperWizardService.new

    code = 'numberOfResultsMapper = function(data) { this is invalid }'
    result = service.test_mapper(
      mapper_type:  'numberOfResultsMapper',
      code:         code,
      html_content: '<html>test</html>'
    )

    assert_not result[:success]
    assert_includes result[:error], 'JavaScript error'
  end

  test 'test_mapper handles JavaScript runtime errors' do
    service = MapperWizardService.new

    code = 'numberOfResultsMapper = function(data) { return nonexistent.value; }'
    result = service.test_mapper(
      mapper_type:  'numberOfResultsMapper',
      code:         code,
      html_content: '<html>test</html>'
    )

    # Runtime errors must be surfaced, not silently swallowed into a 0 result -
    # a real user needs to know their mapper crashed rather than think it legitimately
    # found zero results.
    assert_not result[:success]
    assert_includes result[:error], 'JavaScript error'
  end

  test 'test_mapper with real HTML parsing' do
    service = MapperWizardService.new

    html = '<html><body><p>Found 100 results</p></body></html>'
    code = <<~JS
      numberOfResultsMapper = function(data) {
        var match = data.match(/(\\d+)\\s+results/);
        return match ? parseInt(match[1]) : 0;
      }
    JS

    result = service.test_mapper(
      mapper_type:  'numberOfResultsMapper',
      code:         code,
      html_content: html
    )

    assert result[:success]
    assert_equal 100, result[:result]
  end

  test 'test_mapper with docsMapper parsing HTML' do
    service = MapperWizardService.new

    html = '<html><div class="result"><a href="/doc1">Title 1</a></div><div class="result"><a href="/doc2">Title 2</a></div></html>'
    code = <<~JS
      docsMapper = function(data) {
        var docs = [];
        var blocks = data.split('<div class="result">');
        for (var i = 1; i < blocks.length; i++) {
          var urlMatch = blocks[i].match(/href="([^"]+)"/);
          var titleMatch = blocks[i].match(/>([^<]+)<\\/a>/);
          if (urlMatch && titleMatch) {
            docs.push({
              id: urlMatch[1],
              title: titleMatch[1]
            });
          }
        }
        return docs;
      }
    JS

    result = service.test_mapper(
      mapper_type:  'docsMapper',
      code:         code,
      html_content: html
    )

    assert result[:success]
    assert_equal 2, result[:result].length
    assert_equal '/doc1', result[:result][0]['id']
    assert_equal 'Title 1', result[:result][0]['title']
    assert_equal '/doc2', result[:result][1]['id']
    assert_equal 'Title 2', result[:result][1]['title']
  end

  test 'generate_mappers requires API key' do
    service = MapperWizardService.new
    result = service.generate_mappers('<html>test</html>')

    assert_not result[:success]
    assert_equal 'API key required', result[:error]
  end

  test 'generate_mappers requires HTML content' do
    service = MapperWizardService.new(api_key: 'sk-test')
    result = service.generate_mappers('')

    assert_not result[:success]
    assert_equal 'HTML content required', result[:error]
  end

  test 'refine_mapper requires API key' do
    service = MapperWizardService.new
    result = service.refine_mapper(
      mapper_type:  'numberOfResultsMapper',
      current_code: 'numberOfResultsMapper = function(data) { return 0; }',
      feedback:     'Make it better',
      html_content: '<html>test</html>'
    )

    assert_not result[:success]
    assert_equal 'API key required', result[:error]
  end

  test 'extract_single_function extracts numberOfResultsMapper' do
    service = MapperWizardService.new

    # NOTE: heredoc adds newline at start, so we need to strip or use a simple string
    code = "numberOfResultsMapper = function(data) {\n  return data.length;\n}\n\ndocsMapper = function(data) {\n  return [];\n}"

    # Use send to test private method
    result = service.send(:extract_single_function, code, 'numberOfResultsMapper')

    assert_predicate result, :present?, 'Expected to extract numberOfResultsMapper function'
    assert_includes result, 'numberOfResultsMapper', 'Expected result to include function name'
    assert_includes result, 'return data.length', 'Expected result to include return statement'
    assert_not result.include?('docsMapper'), 'Expected result to not include docsMapper'
  end

  test 'extract_single_function extracts docsMapper' do
    service = MapperWizardService.new

    code = "numberOfResultsMapper = function(data) {\n  return 0;\n}\n\ndocsMapper = function(data) {\n  var docs = [];\n  return docs;\n}"

    result = service.send(:extract_single_function, code, 'docsMapper')

    assert_predicate result, :present?, 'Expected to extract docsMapper function'
    assert_includes result, 'docsMapper', 'Expected result to include function name'
    assert_includes result, 'var docs = []', 'Expected result to include var docs'
    assert_not result.include?('numberOfResultsMapper'), 'Expected result to not include numberOfResultsMapper'
  end

  test 'extract_single_function returns nil for missing function' do
    service = MapperWizardService.new

    code = "someOtherFunction = function(data) {\n  return 0;\n}"

    result = service.send(:extract_single_function, code, 'numberOfResultsMapper')

    assert_nil result
  end

  test 'extract_functions_from_response extracts both functions from separate code blocks' do
    service = MapperWizardService.new

    # Build the markdown content with explicit newlines to ensure proper parsing
    content = "Here are the mapper functions:\n\n```javascript\nnumberOfResultsMapper = function(data) {\n  return 42;\n}\n```\n\n```javascript\ndocsMapper = function(data) {\n  return [{id: \"1\", title: \"Test\"}];\n}\n```"

    result = service.send(:extract_functions_from_response, content)

    assert result[:success], "Expected success but got: #{result[:error]}"
    assert_predicate result[:number_of_results_mapper], :present?, 'Expected number_of_results_mapper to be present'
    assert_predicate result[:docs_mapper], :present?, 'Expected docs_mapper to be present'
    assert_includes result[:number_of_results_mapper], 'numberOfResultsMapper'
    assert_includes result[:docs_mapper], 'docsMapper'
  end

  test 'extract_functions_from_response handles combined code block' do
    service = MapperWizardService.new

    content = "Here are the mapper functions:\n\n```javascript\nnumberOfResultsMapper = function(data) {\n  return 42;\n}\n\ndocsMapper = function(data) {\n  return [];\n}\n```"

    result = service.send(:extract_functions_from_response, content)

    assert result[:success], "Expected success but got: #{result[:error]}"
    assert_predicate result[:number_of_results_mapper], :present?, 'Expected number_of_results_mapper to be present'
    assert_predicate result[:docs_mapper], :present?, 'Expected docs_mapper to be present'
  end

  test 'extract_functions_from_response returns error when no code found' do
    service = MapperWizardService.new

    content = 'Here is some text without any code blocks.'

    result = service.send(:extract_functions_from_response, content)

    assert_not result[:success]
    assert_equal 'No JavaScript code found in response', result[:error]
  end

  test 'strip_boilerplate removes scripts, styles, comments, svg, and noscript' do
    service = MapperWizardService.new

    html = <<~HTML
      <html>
        <head>
          <style>body { color: red; }</style>
          <script src="app.js">var x = 1;</script>
        </head>
        <body>
          <!-- a comment -->
          <svg viewBox="0 0 10 10"><circle r="5"></circle></svg>
          <noscript>Enable JS</noscript>
          <div class="entry-title">Real content</div>
        </body>
      </html>
    HTML

    result = service.send(:strip_boilerplate, html)

    assert_not_includes result, '<style'
    assert_not_includes result, '<script'
    assert_not_includes result, 'a comment'
    assert_not_includes result, '<svg'
    assert_not_includes result, 'Enable JS'
    assert_includes result, 'entry-title'
  end

  test 'strip_boilerplate preserves ld+json and application/json script tags' do
    service = MapperWizardService.new

    html = '<script type="application/ld+json">{"result": "keep me"}</script>' \
           '<script type="application/json">{"other": "keep me too"}</script>' \
           '<script>var drop = "me";</script>'

    result = service.send(:strip_boilerplate, html)

    assert_includes result, 'keep me'
    assert_includes result, 'keep me too'
    assert_not_includes result, 'drop'
  end

  test 'truncate_for_llm leaves short text untouched' do
    service = MapperWizardService.new

    text, truncated = service.send(:truncate_for_llm, 'short text', 100)

    assert_equal 'short text', text
    assert_not truncated
  end

  test 'truncate_for_llm truncates text longer than the limit' do
    service = MapperWizardService.new

    text, truncated = service.send(:truncate_for_llm, 'a' * 200, 100)

    assert_equal 100, text.length
    assert truncated
  end

  test 'generate_mappers and refine_mapper do not mutate global RubyLLM.config.openai_api_key' do
    previous_key = RubyLLM.config.openai_api_key
    RubyLLM.config.openai_api_key = 'global-sentinel-key'

    mapper = "```javascript\nnumberOfResultsMapper = function(data) { return 1; }\n```\n```javascript\ndocsMapper = function(data) { return []; }\n```"
    auth_headers = []
    stub_request(:post, 'https://api.openai.com/v1/responses')
      .with do |request|
        auth_headers << request.headers['Authorization']
        true
      end
      .to_return(status: 200, headers: { 'Content-Type' => 'application/json' }, body: {
        id:     'resp_isolated',
        object: 'response',
        status: 'completed',
        model:  LlmProvider.find('openai').default_model,
        output: [ { type: 'message', role: 'assistant', content: [ { type: 'output_text', text: mapper } ] } ],
        usage:  { input_tokens: 1, output_tokens: 1, total_tokens: 2 },
      }.to_json)

    service = MapperWizardService.new(api_key: 'request-scoped-key')

    generated = service.generate_mappers('<main>Results</main>')
    assert generated[:success], "Generation failed: #{generated[:error]}"
    assert_equal 'global-sentinel-key', RubyLLM.config.openai_api_key

    refined = service.refine_mapper(
      mapper_type:  'docsMapper',
      current_code: 'docsMapper = function(data) { return []; }',
      feedback:     'Extract the results',
      html_content: '<main>Results</main>'
    )
    assert refined[:success], "Refinement failed: #{refined[:error]}"
    assert_equal 'global-sentinel-key', RubyLLM.config.openai_api_key
    assert_equal [ 'Bearer request-scoped-key', 'Bearer request-scoped-key' ], auth_headers
  ensure
    RubyLLM.config.openai_api_key = previous_key
  end

  test 'concurrent generate_mappers and refine_mapper calls isolate API keys per request' do
    previous_key = RubyLLM.config.openai_api_key
    RubyLLM.config.openai_api_key = nil

    mapper = "```javascript\nnumberOfResultsMapper = function(data) { return 1; }\n```\n```javascript\ndocsMapper = function(data) { return []; }\n```"
    mutex = Mutex.new
    recorded = []
    stub_request(:post, 'https://api.openai.com/v1/responses')
      .with do |request|
        mutex.synchronize do
          recorded << { auth: request.headers['Authorization'], body: request.body }
        end
        true
      end
      .to_return(status: 200, headers: { 'Content-Type' => 'application/json' }, body: {
        id:     'resp_concurrent',
        object: 'response',
        status: 'completed',
        model:  LlmProvider.find('openai').default_model,
        output: [ { type: 'message', role: 'assistant', content: [ { type: 'output_text', text: mapper } ] } ],
        usage:  { input_tokens: 1, output_tokens: 1, total_tokens: 2 },
      }.to_json)

    # Interleave two concurrent refine_mapper calls
    entered = Queue.new
    release = Queue.new

    first_refine = MapperWizardService.new(api_key: 'sk-first-refine')
    first_refine.define_singleton_method(:strip_boilerplate) do |html|
      entered << true
      release.pop
      super(html)
    end
    second_refine = MapperWizardService.new(api_key: 'sk-second-refine')

    t1 = Thread.new do
      first_refine.refine_mapper(
        mapper_type:  'docsMapper',
        current_code: 'docsMapper = function(data) { return []; }',
        feedback:     'FIRST_REFINE_PROMPT',
        html_content: '<main>First</main>'
      )
    end
    wait_for_entry(entered, t1)
    second_result = second_refine.refine_mapper(
      mapper_type:  'docsMapper',
      current_code: 'docsMapper = function(data) { return []; }',
      feedback:     'SECOND_REFINE_PROMPT',
      html_content: '<main>Second</main>'
    )
    release << true
    first_result = t1.value

    assert first_result[:success], "First refine failed: #{first_result[:error]}"
    assert second_result[:success], "Second refine failed: #{second_result[:error]}"

    first_req = recorded.find { |r| r[:body].include?('FIRST_REFINE_PROMPT') }
    second_req = recorded.find { |r| r[:body].include?('SECOND_REFINE_PROMPT') }
    assert first_req, 'No recorded request carried FIRST_REFINE_PROMPT'
    assert second_req, 'No recorded request carried SECOND_REFINE_PROMPT'
    assert_equal 'Bearer sk-first-refine', first_req[:auth]
    assert_equal 'Bearer sk-second-refine', second_req[:auth]

    # Interleave two concurrent generate_mappers calls
    recorded.clear
    entered_gen = Queue.new
    release_gen = Queue.new

    first_gen = MapperWizardService.new(api_key: 'sk-first-gen')
    first_gen.define_singleton_method(:strip_boilerplate) do |html|
      entered_gen << true
      release_gen.pop
      super(html)
    end
    second_gen = MapperWizardService.new(api_key: 'sk-second-gen')

    t2 = Thread.new { first_gen.generate_mappers('<main>FIRST_GEN_HTML</main>') }
    wait_for_entry(entered_gen, t2)
    second_gen_result = second_gen.generate_mappers('<main>SECOND_GEN_HTML</main>')
    release_gen << true
    first_gen_result = t2.value

    assert first_gen_result[:success], "First generate failed: #{first_gen_result[:error]}"
    assert second_gen_result[:success], "Second generate failed: #{second_gen_result[:error]}"

    first_gen_req = recorded.find { |r| r[:body].include?('FIRST_GEN_HTML') }
    second_gen_req = recorded.find { |r| r[:body].include?('SECOND_GEN_HTML') }
    assert first_gen_req, 'No recorded request carried FIRST_GEN_HTML'
    assert second_gen_req, 'No recorded request carried SECOND_GEN_HTML'
    assert_equal 'Bearer sk-first-gen', first_gen_req[:auth]
    assert_equal 'Bearer sk-second-gen', second_gen_req[:auth]
    assert_nil RubyLLM.config.openai_api_key
  ensure
    RubyLLM.config.openai_api_key = previous_key
  end

  private

  # Waits for a worker thread to signal that it reached the stubbed hook. If the thread
  # ends early (e.g. an error caught by the service), fail instead of blocking forever.
  def wait_for_entry queue, thread
    return if queue.pop(timeout: 5)

    flunk "Worker thread never reached strip_boilerplate (alive: #{thread.alive?}, result: #{thread.alive? ? 'n/a' : thread.value.inspect})"
  end
end
