# frozen_string_literal: true

# == Schema Information
#
# Table name: search_endpoints
#
#  id                            :bigint           not null, primary key
#  api_method                    :string(255)
#  archived                      :boolean          default(FALSE)
#  basic_auth_credential         :string(4000)
#  custom_headers                :string(6000)
#  endpoint_url                  :string(500)
#  mapper_code                   :text(65535)
#  name                          :string(255)
#  options                       :json
#  proxy_requests                :boolean          default(FALSE)
#  requests_per_minute           :integer          default(0)
#  search_engine                 :string(50)
#  test_query                    :text(65535)
#  created_at                    :datetime         not null
#  updated_at                    :datetime         not null
#  mapper_based_search_engine_id :string(255)
#  owner_id                      :integer
#
# Indexes
#
#  index_search_endpoints_on_owner_id_and_id  (owner_id,id)
#

class SearchEndpoint < ApplicationRecord
  # Associations
  # too late now!
  # rubocop:disable-next Rails/HasAndBelongsToMany
  has_and_belongs_to_many :teams,
                          join_table: 'teams_search_endpoints'

  belongs_to :owner,
             class_name: 'User', optional: true

  has_many   :tries, dependent: :nullify, inverse_of: :search_endpoint

  # Serialization
  serialize :custom_headers, coder: JSON

  # Concerns
  include MaskableCredential

  # Scopes
  include ForUserScope

  # Encryption
  encrypts :basic_auth_credential, deterministic: false

  scope :not_archived, -> { where(archived: false) }

  after_initialize do |se|
    se.archived = false if se.archived.nil?
  end

  # Validations
  validates :search_engine, presence: true
  validates :endpoint_url, presence: true
  validates :api_method, presence: true
  validates :requests_per_minute,
            numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 100_000 },
            allow_nil:    true
  validates :options, json_format: true, allow_blank: true
  validates :custom_headers, json_format: { normalize_values: true }, allow_blank: true
  validate :validate_proxy_requests_api_method
  validate :validate_auto_api_method_requires_searchapi
  validate :validate_proxy_required_for_hidden_credentials
  validate :validate_proxy_required_for_all_endpoints
  validate :validate_mapper_code_immutable_for_preset
  validate :validate_search_engine_enabled, if: :search_engine_changing?

  TEAM_SHARING_MESSAGE = 'Static File endpoints cannot be shared with teams. Share the case instead.'

  def team_shareable?
    'static' != search_engine && (!persisted? || 'static' != search_engine_in_database)
  end

  def fullname
    label = mapper_based_search_engine&.name || SearchEngine.label(search_engine)
    name.presence || middle_truncate([ label, endpoint_url ].compact_blank.join(' '))
  end

  # mapper_based_search_engine_id is a plain string column (see DEFINITIONS in
  # MapperBasedSearchEngine), not a foreign key, so this can't be a real belongs_to.
  def mapper_based_search_engine
    MapperBasedSearchEngine.find(mapper_based_search_engine_id)
  end

  def search_engine_enabled?
    SearchEngine.enabled?(mapper_based_search_engine_id.presence || search_engine)
  end

  def mark_archived
    self.archived = true
  end

  # Keeps every preset-linked endpoint's mapper_code in sync with the current
  # db/mapper_based_search_engines/*.js it was created from - see
  # validate_mapper_code_immutable_for_preset below for why mapper_code otherwise can't
  # change for these endpoints. Run once at boot (config/initializers/
  # sync_mapper_based_search_engine_code.rb) so updating a mapper file (e.g. adding Vespa's
  # ratedDocsQueryParamsMapper) reaches every existing endpoint automatically, not just ones
  # created afterward.
  #
  # No dedicated "last synced" column: mapper_code can only change here or at creation (see
  # validate_mapper_code_immutable_for_preset), so an endpoint's own updated_at already says
  # when that last happened - anything older than the mapper file itself is stale. update_all
  # bypasses validations/callbacks (mapper_code is otherwise immutable) and sets updated_at
  # itself, so a synced endpoint isn't seen as stale again next boot.
  def self.sync_stale_mapper_based_search_engine_code!
    # MapperBasedSearchEngine.all returns a plain in-memory Array (see its DEFINITIONS
    # constant), not an ActiveRecord relation, so find_each doesn't apply here.
    # rubocop:disable Rails/FindEach
    MapperBasedSearchEngine.all.each do |definition|
      # rubocop:enable Rails/FindEach
      mtime = File.mtime(Rails.root.join(definition.mapper_file))

      where(mapper_based_search_engine_id: definition.id)
        .where(updated_at: ...mtime)
        .update_all(mapper_code: definition.mapper_code, updated_at: Time.current)
    end
  end

  def mark_archived!
    mark_archived
    save
  end

  # Cases per search endpoint for list pages, in one grouped query. A case is
  # counted once however many of its tries use the endpoint.
  def self.cases_count_by_search_endpoint_id search_endpoint_ids
    Case.joins(:tries).where(tries: { search_endpoint_id: search_endpoint_ids })
      .group('tries.search_endpoint_id').distinct.count(:id)
  end

  # Find an existing endpoint owned by or shared with the user, or build a new one.
  # basic_auth_credential is excluded from the lookup because it is non-deterministically
  # encrypted and cannot be queried with find_by.
  # proxy_requests defaults to false when omitted so lookup matches the DB default; callers
  # that use a proxied endpoint must pass proxy_requests explicitly.
  def self.find_or_initialize_for_user user, params
    normalized = params.to_h.symbolize_keys
    normalized[:proxy_requests] = false if normalized[:proxy_requests].nil?

    lookup_keys = [ :search_engine, :endpoint_url, :api_method, :proxy_requests ]
    lookup_params = normalized.slice(*lookup_keys)

    if lookup_keys.all? { |key| lookup_params.key?(key) }
      # These four fields do not identify an endpoint uniquely - the same URL
      # can be registered more than once with different options or credentials.
      # find_by would take whichever row the database happened to return first,
      # which is not defined and does differ between adapters. Take the lowest-id
      # match instead, so the same import always attaches the same endpoint.
      endpoint = user.search_endpoints_involved_with.where(lookup_params).order(:id).first
      return endpoint if endpoint
    end

    endpoint = new(normalized)
    endpoint.owner = user
    endpoint
  end

  private

  def middle_truncate str, total: 30, lead: 15, trail: 15
    str.truncate(total, omission: "#{str.first(lead)}...#{str.last(trail)}")
  end

  def search_engine_changing?
    new_record? || will_save_change_to_search_engine? || will_save_change_to_mapper_based_search_engine_id?
  end

  # An engine that is off (Admin > Search Engines) can't be chosen for a new endpoint or switched to.
  # Existing endpoints already on it can still be edited otherwise.
  def validate_search_engine_enabled
    errors.add(:base, SearchEngine::TURNED_OFF_MESSAGE) unless search_engine_enabled?
  end

  def validate_proxy_requests_api_method
    errors.add(:api_method, 'cannot be JSONP when proxy_request is enabled') if proxy_requests? && 'JSONP' == api_method
  end

  # AUTO only resolves to a concrete GET/POST for mapper-based search engines (see
  # Try#resolved_api_method and MapperBasedSearchEngine) - splainer-search's other
  # preprocessors (Solr/ES/etc.) don't understand it, so allowing it there would silently
  # break every search against that endpoint.
  def validate_auto_api_method_requires_searchapi
    errors.add(:api_method, 'AUTO is only supported for Search API (mapper-based) endpoints') if 'AUTO' == api_method && 'searchapi' != search_engine
  end

  def validate_proxy_required_for_hidden_credentials
    return unless Rails.application.config.require_proxy_with_basic_auth_credentials
    return if basic_auth_credential.blank?

    errors.add(:proxy_requests, 'must be enabled when basic auth credentials are present') unless proxy_requests?
  end

  def validate_proxy_required_for_all_endpoints
    return unless Rails.application.config.require_proxy_for_all_search_endpoints
    return if proxy_requests?

    errors.add(:proxy_requests, 'must be enabled: this Quepid instance requires all search requests to be proxied')
  end

  # mapper_code is copied in once from MapperBasedSearchEngine when a preset-linked endpoint
  # is created; after that it's kept in sync automatically (see
  # self.sync_stale_mapper_based_search_engine_code!), so direct edits (e.g. via the Mapper
  # Wizard) would just get silently overwritten - block them instead. Only applies to
  # existing records: the initial copy on creation must go through untouched.
  def validate_mapper_code_immutable_for_preset
    return unless persisted? && mapper_based_search_engine_id.present? && mapper_code_changed?

    errors.add(:mapper_code, 'is managed automatically for this search endpoint and cannot be edited directly')
  end
end
