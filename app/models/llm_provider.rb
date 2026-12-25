# frozen_string_literal: true

# One LLM vendor an AI Judge can be pointed at, and the registry of all of them.
#
# Not an ActiveRecord model: the set of providers is code, not data. A judge stores
# only the provider's `key` in its `judge_options[:llm_provider]`, and everything the
# app knows about that provider is looked up here. Single source of truth for the
# provider dropdown and the preset/help panel in app/views/ai_judges/_form.html.erb:
# adding a provider means adding an entry to DEFINITIONS.
class LlmProvider
  include ActiveModel::Model
  include ActiveModel::Attributes

  # What a chat-completions judge is told: the rating scale it should use, the
  # JSON shape to answer in, and worked examples -- all of which a chat model
  # needs because none of it is part of the request otherwise.
  CHAT_SYSTEM_PROMPT = <<~TEXT
    You are evaluating the results from a search engine. For each query, you will be provided with multiple documents. Your task is to evaluate each document and assign a judgment on a scale of 0 to 3, where:
    - 0 indicates the document is irrelevant to the query.
    - 1 indicates the document is somewhat relevant to the query.
    - 2 indicates the document is mostly relevant to the query.
    - 3 indicates the document is perfectly relevant to the query.

    For each document, provide:
    1. An explanation of the judgment.
    2. The judgment value.

    The response should be in the following JSON format:
    {
      "explanation": "Your detailed reasoning behind the judgment",
      "judgment": <numeric value>
    }

    Here is an example:
    User:
    Query: Farm animals

    doc1:
      title: All about farm animals
      abstract: This document is all about farm animals
    Assistant:
    {
      "explanation": "This document appears to perfectly respond to the user's query",
      "judgment": 3
    }

    User:
    Query: Farm animals

    doc2:
      title: Somewhat about farm animals
      abstract: This document somewhat talks about farm animals
    Assistant:
    {
      "explanation": "This document is somewhat relevant to the user's query",
      "judgment": 1
    }

    User:
    Query: Farm animals

    doc3:
      title: This document has nothing to do with farm animals
      abstract: We will talk about everything except for farm animals.
    Assistant:
    {
      "explanation": "This document is not relevant at all to the user's query",
      "judgment": 0
    }
  TEXT

  # Jev needs almost none of that. Its rating scale comes from the book
  # (Book#scale / #scale_with_labels, copied from a scorer, via JudgeScale) and is
  # sent as the question's `criteria` by LlmJudgeAdapters::Jev -- so the prompt
  # must not restate it: CHAT_SYSTEM_PROMPT's hardcoded 0-3 would contradict any
  # book on a different scale. What is left worth saying is what to weigh.
  JEV_SYSTEM_PROMPT = <<~TEXT
    Judge how well the document satisfies the user's query and, when one is given, the stated information need.

    Weigh what the document is actually about and how specific it is to the query -- not its length, style or formatting. A document that merely mentions the query's words without addressing it is not relevant.

    The rating scale and the meaning of each rating come from the book and are sent with this request; rate against those, and say nothing about output format.
  TEXT

  # Pulled out of DEFINITIONS because this much HTML inline would crowd out the rest
  # of the registry entry.
  JEV_HELP_HTML = <<~HTML.squish
    <strong>TypeSafe Jev</strong> &mdash; A typed evaluation model rather than a
    chat model: it answers with a rating, a probability distribution and a
    confidence, and cannot return a rating outside your scale.<br>
    <b>URL:</b> <code>https://api.typesafe.ai</code> (fixed)<br>
    <b>Model:</b> <code>jev-latest</code>, or a specific version to pin it<br>
    <b>Key:</b> Your TypeSafe API key from
    <a href="https://console.typesafe.ai/keys" target="_blank" rel="noopener">console.typesafe.ai/keys</a><br>
    <b>API Version:</b> Not used<br>
    The rating scale and labels (from a book or a picked scorer) become the
    question's criteria, so a Jev judge must be run against one, and the text
    below is sent as that question's instructions &mdash; not as a system
    prompt. It writes no prose, so the explanation Quepid stores is built from
    the score, confidence and distribution.
  HTML

  # Images are opt-in on Jev (ADR 0009 D1).
  JEV_IMAGES_HELP_HTML = '<b>Images:</b> Off unless <b>Judge with images</b> is ticked.'

  # Filled into the Ollama entry by .all -- see runtime_settings.
  OLLAMA_HELP_HTML = <<~HTML.squish
    <strong>Ollama</strong> &mdash; Local models via the Ollama container.<br>
    <b>URL:</b> <code>%<url>s</code><br>
    <b>Model:</b> e.g. <code>qwen3:0.6b</code>, <code>llama3</code><br>
    <b>Key:</b> Leave blank -- Ollama doesn't check one<br>
    <b>API Version:</b> Leave blank
  HTML

  attribute :key,                   :string
  # Shown in the AI Judge form's provider dropdown.
  attribute :label,                 :string
  # Filled into the form when this provider is picked.
  attribute :default_service_url,   :string
  attribute :default_model,         :string
  # Blank for providers that don't use one.
  attribute :default_api_version,   :string, default: ''
  # Provider guidance rendered into the form's help panel.
  attribute :help_html,             :string
  # judge_options fields the form locks for this provider, for settings the vendor
  # fixes rather than the team choosing.
  attribute :read_only_fields,      default: -> { [] }
  # The LlmJudgeAdapters class that speaks this vendor's dialect.
  attribute :adapter,               :string, default: LlmJudgeAdapters::DEFAULT_ADAPTER
  # How the API key is sent: :bearer, :api_key or :x_api_key.
  attribute :auth_style,            default: :bearer
  # What a new judge on this provider is told, and what the form offers when switching
  # to it -- a chat model needs the scale and an output format spelled out, a typed
  # model does not.
  attribute :default_system_prompt, :string, default: CHAT_SYSTEM_PROMPT
  # What the form calls that text: a system prompt to a chat model, but instructions
  # on a question to a typed one.
  attribute :prompt_label,          :string, default: 'System prompt'
  attribute :prompt_hint,           :string
  # judge_options this provider understands beyond the common ones, as
  # key => { label:, hint:, ... }, so the form can offer them instead of leaving
  # people to hand-edit JSON.
  attribute :option_fields,         default: -> { {} }
  # Whether the API takes a document's image as an image URL. The AI Judge form shows
  # the include-images switch disabled for a provider that does not, and the adapter
  # never attaches one, whatever the judge's own setting says.
  attribute :supports_images,       :boolean, default: true
  # What a judge that never saved the include-images switch gets, and where the form starts
  # that switch for this provider (ADR 0009 D1).
  attribute :images_by_default,     :boolean, default: true
  # How the image may reach the model (ADR 0009 D11): 'url' (the provider downloads it) and/or
  # 'base64' (Quepid downloads it and sends the bytes). The first is the default.
  attribute :image_types,           default: -> { %w[url] }
  # { min:, max:, recommended: } pixels for the image's shorter side when Quepid resizes it before
  # sending it as base64 (ADR 0009 D10), from the vendor's API limits. A judge that leaves the size
  # blank gets the recommended one. nil: no resizing offered.
  attribute :image_dimensions
  # Replaces the generic images line in the help panel for a provider that handles images its
  # own way.
  attribute :images_help_html, :string

  DEFINITIONS = [
    {
      key:                 'openai',
      label:               'OpenAI',
      default_service_url: 'https://api.openai.com',
      default_model:       'gpt-6-luna',
      image_types:         %w[url base64],
      # No minimum is documented. High detail fits images within 2048px on current models, and
      # tile-based models (gpt-4o, gpt-4.1) then scale the shorter side to 768px:
      # https://developers.openai.com/api/docs/guides/images-vision
      image_dimensions:    { min: 32, max: 2048, recommended: 768 },
      help_html:           <<~HTML.squish,
        <strong>OpenAI</strong> &mdash; Direct API access.<br>
        <b>URL:</b> <code>https://api.openai.com</code><br>
        <b>Model:</b> e.g. <code>gpt-6-luna</code><br>
        <b>Key:</b> Your OpenAI API key (starts with <code>sk-</code>)<br>
        <b>API Version:</b> Leave blank
      HTML
    },
    {
      key:                 'azure_openai',
      label:               'Azure OpenAI',
      auth_style:          :api_key,
      default_service_url: 'https://RESOURCE.openai.azure.com',
      default_model:       'gpt-6-luna',
      # The same OpenAI models, so the same image handling as the OpenAI entry.
      image_types:         %w[url base64],
      image_dimensions:    { min: 32, max: 2048, recommended: 768 },
      help_html:           <<~HTML.squish,
        <strong>Azure OpenAI</strong> &mdash; OpenAI models hosted on Azure.<br>
        <b>URL:</b> <code>https://YOUR-RESOURCE.openai.azure.com</code><br>
        <b>Model:</b> Your deployment name, e.g. <code>gpt-6-luna</code>, <code>gpt-6-sol</code><br>
        <b>Key:</b> Azure resource API key<br>
        <b>API Version:</b> Set to use deployment-based routing
        (e.g. <code>2024-12-01-preview</code>), or leave blank for <code>/openai/v1/</code> path
      HTML
    },
    {
      key:                 'azure_ai_foundry',
      label:               'Azure AI Foundry',
      auth_style:          :api_key,
      default_service_url: 'https://RESOURCE.services.ai.azure.com',
      default_api_version: '2025-01-01-preview',
      default_model:       'gpt-6-luna',
      help_html:           <<~HTML.squish,
        <strong>Azure AI Foundry</strong> &mdash; Unified Azure AI endpoint.<br>
        <b>URL:</b> <code>https://YOUR-RESOURCE.services.ai.azure.com</code><br>
        <b>Model:</b> Model name, e.g. <code>gpt-6-luna</code><br>
        <b>Key:</b> Azure AI services key<br>
        <b>API Version:</b> Defaults to <code>2025-01-01-preview</code>
      HTML
    },
    {
      key:                 'azure_ai_foundry_serverless',
      label:               'Azure AI Foundry (Serverless)',
      auth_style:          :api_key,
      default_service_url: 'https://MODEL-NAME.REGION.models.ai.azure.com',
      default_model:       '',
      help_html:           <<~HTML.squish,
        <strong>Azure AI Foundry (Serverless)</strong> &mdash;
        Models-as-a-Service pay-per-token endpoint.<br>
        <b>URL:</b> <code>https://MODEL-NAME.REGION.models.ai.azure.com</code><br>
        <b>Model:</b> Model name from the deployment<br>
        <b>Key:</b> Serverless endpoint key<br>
        <b>API Version:</b> Leave blank
      HTML
    },
    {
      key:                 'azure_ai_foundry_anthropic',
      label:               'Azure AI Foundry (Anthropic)',
      adapter:             'LlmJudgeAdapters::Anthropic',
      auth_style:          :x_api_key,
      default_service_url: 'https://RESOURCE.services.ai.azure.com/anthropic',
      default_model:       'claude-haiku-5-5',
      help_html:           <<~HTML.squish,
        <strong>Azure AI Foundry (Anthropic)</strong> &mdash; Claude models via
        Azure using the native Anthropic Messages API.<br>
        <b>URL:</b> <code>https://YOUR-RESOURCE.services.ai.azure.com/anthropic</code><br>
        <b>Model:</b> e.g. <code>claude-haiku-5-5</code><br>
        <b>Key:</b> Azure AI services key (sent as <code>x-api-key</code> header)<br>
        <b>API Version:</b> Leave blank (the <code>anthropic-version</code> header is set automatically)
      HTML
    },
    {
      key:                 'anthropic',
      label:               'Anthropic',
      adapter:             'LlmJudgeAdapters::Anthropic',
      auth_style:          :x_api_key,
      default_service_url: 'https://api.anthropic.com',
      default_model:       'claude-sonnet-5-5',
      help_html:           <<~HTML.squish,
        <strong>Anthropic</strong> &mdash; Direct Anthropic API access.<br>
        <b>URL:</b> <code>https://api.anthropic.com</code><br>
        <b>Model:</b> e.g. <code>claude-opus-5-5</code>, <code>claude-sonnet-5-5</code><br>
        <b>Key:</b> Your Anthropic API key (sent as <code>x-api-key</code> header)<br>
        <b>API Version:</b> Leave blank
      HTML
    },
    {
      key:                 'google_gemini',
      label:               'Google Gemini',
      default_service_url: 'https://generativelanguage.googleapis.com/v1beta/openai',
      default_model:       'gemini-3.8-flash',
      # Its OpenAI-compatible endpoint takes base64 data: URLs. No pixel limits are documented;
      # an image within 384px costs a flat 258 tokens, larger ones are tiled at 768px:
      # https://ai.google.dev/gemini-api/docs/openai, https://ai.google.dev/gemini-api/docs/tokens
      image_types:         %w[url base64],
      image_dimensions:    { min: 32, max: 2048, recommended: 384 },
      help_html:           <<~HTML.squish,
        <strong>Google Gemini</strong> &mdash; Uses the OpenAI-compatible endpoint.<br>
        <b>URL:</b> <code>https://generativelanguage.googleapis.com/v1beta/openai</code><br>
        <b>Model:</b> e.g. <code>gemini-3.8-flash</code><br>
        <b>Key:</b> Your Google AI API key<br>
        <b>API Version:</b> Leave blank
      HTML
    },
    # URL and help text come from config at lookup time -- see runtime_settings.
    {
      key:             'ollama',
      label:           'Ollama',
      default_model:   'qwen3:0.6b',
      # Its OpenAI-compatible endpoint rejects image URLs ("please use base64 encoded
      # data instead"), whichever model is behind it.
      supports_images: false,
    },
    # Jev is a typed "System One" model, not a chat model, so it speaks through its own
    # adapter (LlmJudgeAdapters::Jev; docs/adr/0001). That adapter sends the scale as the
    # question's criteria, so without one there is nothing to ask: AiJudges::WizardController
    # and the form refuse to preview it and a judging run can only start from a book.
    {
      key:                   'typesafe_jev',
      label:                 'TypeSafe Jev',
      adapter:               'LlmJudgeAdapters::Jev',
      default_service_url:   'https://api.typesafe.ai',
      default_model:         'jev-latest',
      read_only_fields:      %w[llm_service_url llm_api_version],
      default_system_prompt: JEV_SYSTEM_PROMPT,
      prompt_label:          'Judging instructions',
      prompt_hint:           'Jev has no system prompt: this text is sent as the instructions on the ' \
                             'question it is asked. Say what to weigh -- the rating scale, its labels ' \
                             'and the shape of the answer are part of the request already.',
      help_html:             JEV_HELP_HTML,
      images_by_default:     false,
      image_types:           %w[base64],
      # Each side must be 280-1568px: https://docs.typesafe.ai/images.md
      image_dimensions:      { min: 280, max: 1568, recommended: 300 },
      images_help_html:      JEV_IMAGES_HELP_HTML,
      option_fields:         {
        'jev_min_confidence' => {
          label: 'Minimum confidence',
          type:  :number,
          min:   0,
          max:   1,
          step:  0.1,
          hint:  'Optional, 0 to 1.',
        },
      },
    }
  ].freeze

  class << self
    # Built on each call rather than once, because the Ollama entry depends on
    # Rails.configuration, which tests and deployments override.
    def all
      DEFINITIONS.map { |definition| new(definition.merge(runtime_settings(definition[:key]))) }
    end

    def find key
      all.find { |provider| provider.key == key.to_s }
    end

    # Not just indirection: RuboCop's Rails/FindEach cop mistakes `LlmProvider.all.each`
    # for an ActiveRecord relation and flags it, so callers use this instead.
    def each(&)
      all.each(&)
    end

    # [[label, key], ...] for options_for_select
    def select_options
      all.map { |provider| [ provider.label, provider.key ] }
    end

    def presets
      all.index_by(&:key).transform_values(&:to_preset)
    end

    # Every option a provider declares, keyed by option name, each carrying the provider
    # that owns it -- so the form can render a declared widget whether or not the judge
    # has that option saved yet.
    def option_field_specs
      all.each_with_object({}) do |provider, specs|
        provider.option_fields.each { |key, field| specs[key.to_s] = field.merge(provider: provider.key) }
      end
    end

    # The names of those options, for a controller to permit alongside the common ones.
    def option_keys
      option_field_specs.keys
    end

    # Every prompt the app ships. The AI Judge form uses this to tell a prompt
    # nobody has touched from one somebody wrote, so switching provider can
    # offer the right default without ever clobbering real work.
    def stock_system_prompts
      all.filter_map(&:default_system_prompt).uniq
    end

    private

    # The one entry DEFINITIONS can't spell out: Ollama's URL is deployment config.
    def runtime_settings key
      return {} unless 'ollama' == key

      url = Rails.configuration.ollama_service_url
      { default_service_url: url, help_html: format(OLLAMA_HELP_HTML, url: ERB::Util.html_escape(url)) }
    end
  end

  # Is the scale sent as the question's criteria rather than described in the prompt?
  # That is decided by the dialect the provider speaks, not by the provider.
  def scale_as_criteria?
    adapter.constantize.scale_as_criteria?
  end

  # ActiveModel attributes get no `?` reader of their own.
  def supports_images?
    supports_images
  end

  def images_by_default?
    images_by_default
  end

  # The image types a judge on this provider may pick; none when it takes no images.
  def allowed_image_types
    supports_images? ? image_types : []
  end

  def default_image_type
    allowed_image_types.first
  end

  # Whether the AI Judge form's Advanced section has anything to offer for this provider.
  def advanced_image_settings?
    allowed_image_types.size > 1 || (supports_images? && image_dimensions.present?)
  end

  # A provider that is sent the scale as its criteria has nothing to judge against
  # without one, so it can only be run (or previewed) with a scale in hand.
  def needs_scale?
    scale_as_criteria?
  end

  # The shape the AI Judge wizard (ai_judge_wizard_controller.js) expects for presets[key].
  def to_preset
    {
      llm_service_url:   default_service_url,
      llm_api_version:   default_api_version,
      llm_model:         default_model,
      help:              full_help_html,
      read_only:         read_only_fields,
      system_prompt:     default_system_prompt,
      prompt_label:      prompt_label,
      prompt_hint:       prompt_hint,
      scale_as_criteria: scale_as_criteria?,
      needs_scale:       needs_scale?,
      label:             label,
      supports_images:   supports_images?,
      images_by_default: images_by_default?,
      image_types:       allowed_image_types,
      image_dimensions:  image_dimensions,
    }
  end

  private

  # help_html plus generated notes shared across providers (image support,
  # and Jev's confidence threshold) - kept out of each DEFINITIONS entry so
  # they don't have to be hand-copied into every provider's help text, and
  # out of the form (app/views/ai_judges/_form.html.erb) so the "Judge with
  # images" switch and Minimum confidence field can stay short captions.
  def full_help_html
    [ help_html, images_help_line, confidence_help_line ].compact.join('<br>')
  end

  def images_help_line
    return images_help_html if images_help_html.present?

    if supports_images?
      '<b>Images:</b> Attached as an image URL unless <b>Judge with images</b> is turned off, for text-only models.'
    else
      "<b>Images:</b> #{ERB::Util.html_escape(label)} doesn't support images, so <b>Judge with images</b> is disabled and none are sent."
    end
  end

  def confidence_help_line
    return unless option_fields.key?('jev_min_confidence')

    '<b>Minimum confidence:</b> Jev reports how concentrated its answer is; below this ' \
      'the judgement is marked unrateable instead of rated, with the numbers kept in the ' \
      'explanation -- and, if this judge wakes another when unsure, handed on to it. Leave ' \
      'blank to accept every answer.'
  end
end
