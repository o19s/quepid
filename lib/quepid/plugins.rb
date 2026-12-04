# frozen_string_literal: true

module Quepid
  # Registry of installed plugins: Rails engines in gems that call Quepid::Plugins.register
  # from an initializer. Quepid mounts each at /plugins/<name> and lists those with pages in
  # the sidebar. See docs/plugins.md and docs/adr/0011-plugins.md.
  #
  # Required explicitly from config/application.rb (not autoloaded): engine initializers
  # call it before autoloading is set up, and the registry must survive code reloads.
  # rubocop:disable-next Metrics/ModuleLength
  module Plugins
    API_VERSION = 1
    NAME_FORMAT = /\A[a-z][a-z0-9_]*\z/
    # What a plugin can be (docs/plugins.md, ADR 0011 §2.9). A plugin states one or more.
    TYPES = {
      page:           'Page',
      headless:       'Headless',
      search_engine:  'Search engine',
      judge:          'Judge',
      search_backend: 'Search backend',
      scorer:         'Scorer',
    }.freeze
    # The types this Quepid has hooks for; the others are proposed.
    SUPPORTED_TYPES = [ :page, :headless, :search_engine ].freeze

    class Error < StandardError; end

    Plugin = Data.define(:name, :types, :label, :icon, :description, :vendor, :repository,
                         :engine, :gem_name, :gem_version, :search_engines) do
      def pages?
        types.include?(:page)
      end

      def type_labels
        types.map { |type| TYPES[type] }
      end

      def path
        "plugins/#{name}"
      end
    end

    @registry = {}

    class << self
      # types: what the plugin is, one or more of TYPES' keys.
      # vendor, repository: who makes it and where its source is (an http(s) URL), for the
      # admin list.
      # search_engines: mapper-based search engine presets, in the shape of
      # MapperBasedSearchEngine::DEFINITIONS, with mapper_file relative to the plugin's root.
      # A flat list of checks, one per rule in docs/plugins.md.
      # rubocop:disable-next Metrics/ParameterLists, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
      def register(name:, types:, engine:, quepid_api:, label: nil, icon: nil, description: nil,
                   vendor: nil, repository: nil, search_engines: [])
        name = name.to_s
        types = Array(types).map(&:to_sym)
        fail_for name, "is written for plugin API #{quepid_api}, this Quepid implements #{API_VERSION}" if API_VERSION != quepid_api
        fail_for name, 'is not a valid plugin name (lowercase letters, digits and _)' unless NAME_FORMAT.match?(name)
        fail_for name, 'is already registered' if @registry.key?(name)
        fail_for name, 'needs both label and icon, or neither' if label.present? != icon.present?
        check_types(name, types, label:, search_engines:)
        fail_for name, "repository #{repository.inspect} is not an http(s) URL" if repository.present? && !repository.match?(%r{\Ahttps?://\S+\z})
        fail_for name, 'ships migrations; plugins may not have database tables' if engine.respond_to?(:root) && engine.root&.join('db/migrate')&.exist?

        search_engines = search_engines.each_with_object([]) do |definition, resolved|
          resolved << resolve_search_engine(name, engine, definition, resolved)
        end
        serve_public_images(name, engine)

        spec = gem_spec_for(engine)
        @registry[name] = Plugin.new(name:, types: types.freeze, label:, icon:, description:,
                                     vendor: vendor.presence, repository: repository.presence, engine:,
                                     gem_name: spec&.name, gem_version: spec&.version&.to_s,
                                     search_engines: search_engines.freeze)
      end

      def installed
        @registry.values
      end

      def find name
        @registry[name.to_s]
      end

      # A plugin with no plugin_settings row is enabled.
      def enabled? name
        !PluginSetting.exists?(name: name.to_s, enabled: false)
      end

      def enabled_with_pages
        enabled installed.select(&:pages?)
      end

      # The search engine presets of enabled plugins (MapperBasedSearchEngine.all adds them).
      def search_engines
        enabled(installed.select { |p| p.search_engines.any? }).flat_map(&:search_engines)
      end

      # Called once Rails has initialized (config/application.rb): checks what needs
      # Quepid's models, which cannot be loaded while plugin engines register.
      def check_contributions!
        core_ids = MapperBasedSearchEngine::DEFINITIONS.pluck(:id)
        installed.each do |plugin|
          plugin.search_engines.each do |definition|
            fail_for plugin.name, "search engine #{definition[:id].inspect} is one of Quepid's own" if core_ids.include?(definition[:id])
            MapperBasedSearchEngine.new(definition) # raises on an unknown attribute
          end
        end
      end

      # The user owning the request's Bearer API key, or nil (no key, unknown key, locked user).
      # The same lookup as ApiKeyAuthenticatable#authenticator, for plugins that serve an API.
      def user_for request
        # The parser ApiKeyAuthenticatable uses: "Bearer <key>" and 'Token token="<key>"'.
        token, = ActionController::HttpAuthentication::Token.token_and_options(request)
        return nil if token.blank?

        user = ApiKey.find_by(token_digest: token)&.user
        user unless user.nil? || user.locked?
      end

      # Tests only.
      def reset! registry = {}
        @registry = registry
      end

      private

      def fail_for name, message
        raise Error, "Quepid plugin #{name.inspect} #{message}"
      end

      # The stated types must be known, supported here, and match what the plugin registers.
      def check_types name, types, label:, search_engines:
        fail_for name, "states no type (one or more of #{TYPES.keys.join(', ')})" if types.empty?
        unknown = types - TYPES.keys
        fail_for name, "has unknown type #{unknown.first.inspect}" if unknown.any?
        unsupported = types - SUPPORTED_TYPES
        fail_for name, "is a #{TYPES[unsupported.first]} plugin, which this Quepid does not support yet" if unsupported.any?
        fail_for name, 'is a page plugin, so it needs a label and an icon' if types.include?(:page) != label.present?
        fail_for name, 'is a search engine plugin, so it needs search_engines' if types.include?(:search_engine) != search_engines.any?
      end

      # Plugins as given, less those an administrator disabled.
      def enabled plugins
        return plugins if plugins.empty? # no query on installations without plugins

        disabled = PluginSetting.where(enabled: false, name: plugins.map(&:name)).pluck(:name)
        plugins.reject { |p| disabled.include?(p.name) }
      end

      # listed: this plugin's presets resolved so far, so it cannot list an id twice.
      def resolve_search_engine name, engine, definition, listed
        definition = definition.to_h.symbolize_keys
        id = definition[:id].to_s
        fail_for name, "search engine id #{id.inspect} is not valid (lowercase letters, digits and _)" unless NAME_FORMAT.match?(id)
        taken = installed.flat_map(&:search_engines).pluck(:id)
        fail_for name, "search engine #{id.inspect} is already contributed by another plugin" if taken.include?(id)
        fail_for name, "lists search engine #{id.inspect} twice" if listed.pluck(:id).include?(id)

        fail_for name, 'contributes a search engine but its engine has no root' unless engine.respond_to?(:root) && engine.root
        mapper_file = engine.root.join(definition[:mapper_file].to_s)
        fail_for name, "search engine #{id.inspect} has no mapper file at #{mapper_file}" unless mapper_file.file?

        definition.merge(id:, mapper_file: mapper_file.to_s).freeze
      end

      # A plugin's public/images are served at /images, where the wizard and endpoint lists
      # load engine logos and icons. Quepid's own public files are served first.
      def serve_public_images name, engine
        return unless engine.respond_to?(:root) && engine.root

        public_dir = engine.root.join('public')
        return unless public_dir.directory?

        extra = public_dir.children.map { |child| child.basename.to_s } - [ 'images' ]
        fail_for name, "may only have public/images, not public/#{extra.first}" if extra.any?

        Rails.application.config.middleware.use ActionDispatch::Static, public_dir.to_s
      end

      def gem_spec_for engine
        return nil unless engine.respond_to?(:root) && engine.root

        root = engine.root.to_s
        Gem.loaded_specs.values.find { |spec| spec.full_gem_path == root }
      end
    end
  end
end
