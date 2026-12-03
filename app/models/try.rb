# frozen_string_literal: true

# == Schema Information
#
# Table name: tries
#
#  id                 :integer          not null, primary key
#  ancestry           :string(3072)
#  escape_query       :boolean          default(TRUE)
#  field_spec         :string(500)
#  name               :string(50)
#  number_of_rows     :integer          default(10)
#  query_params       :string(20000)
#  try_number         :integer
#  created_at         :datetime         not null
#  updated_at         :datetime         not null
#  case_id            :integer
#  search_endpoint_id :bigint
#
# Indexes
#
#  index_tries_on_case_id             (case_id)
#  index_tries_on_search_endpoint_id  (search_endpoint_id)
#  ix_queryparam_tryNo                (try_number)
#
# Foreign Keys
#
#  tries_ibfk_1  (case_id => cases.id)
#

require 'solr_arg_parser'
require 'json_arg_parser'

class Try < ApplicationRecord
  has_ancestry orphan_strategy: :adopt

  # Scopes
  # The try created most recently, or nil when the case has none.
  #
  # Deliberately a class method rather than a scope: a scope body that ends in `.first` returns
  # the record when there is one, but Rails falls back to returning the *relation* when the body
  # comes back nil - so an empty case yielded an AssociationRelation, and callers reaching
  # straight for `.try_number` got a NoMethodError instead of a nil.
  def self.latest
    order(id: :desc).first
  end

  # Associations
  belongs_to :case, optional: true # shouldn't be optional, but was in rails 4

  belongs_to :search_endpoint, optional: true # see above too!#dependent: :nullify

  has_many :curator_variables,
           dependent:  :destroy,
           inverse_of: :try

  has_many   :snapshots,
             dependent: :nullify

  has_many :scores, dependent: :nullify, inverse_of: :try

  validates :name, length: { maximum: 50 }

  # Callbacks
  before_create :set_defaults

  def args
    unless search_endpoint.nil?
      case search_endpoint.search_engine
      when 'solr'
        solr_args
      when 'static'
        static_args
      when 'es'
        es_args
      when 'os'
        os_args
      when 'vectara'
        vectara_args
      when 'algolia'
        algolia_args
      when 'searchapi'
        searchapi_args
      end
    end
  end

  # merge the search endpoint and case options together,
  # with search endpoint options taking precedence
  def options
    case_options = normalize_options(self.case&.options)
    search_endpoint_options = normalize_options(search_endpoint&.options)
    merged_hash = case_options.merge(search_endpoint_options)
    JSON.parse(merged_hash.to_json)
  end

  def param
    try_number
  end

  # How the try is labelled in the case header. Mirrors `formattedName()` in
  # app/assets/javascripts/factories/TryFactory.js so the server-rendered header
  # and the client models still in the page agree: a name that already mentions
  # its own try number is shown as-is, anything else gets the number appended.
  def formatted_name
    return name if name.to_s.include?("Try #{try_number}")

    "#{name} - Try #{try_number}"
  end

  def add_curator_vars vars = {}
    return if vars.blank?

    vars.each do |name, value|
      curator_variables.create(name: name, value: value)
    end
  end

  # Saves a new try in the same case as a child of this one, with this try's settings
  # except those given in +changes+, and bumps the case's last_try_number.
  def copy_with changes = {}, curator_vars: curator_vars_map
    copy = self.case.tries.build(
      { escape_query:    escape_query,
        search_endpoint: search_endpoint,
        field_spec:      field_spec,
        number_of_rows:  number_of_rows,
        query_params:    query_params }.merge(changes.compact.symbolize_keys)
    )
    copy.parent = self
    self.case.transaction do
      # Lock without reloading: Case initialization can assign an unsaved default scorer.
      copy.try_number = Case.where(id: case_id).lock.pick(:last_try_number).to_i + 1
      begin
        # A savepoint, so PostgreSQL can retry after the failed insert.
        Try.transaction(requires_new: true) { copy.save! }
      rescue ActiveRecord::ValueTooLong
        copy.parent = nil # the ancestry column is full: restart the chain
        copy.save!
      end
      self.case.update!(last_try_number: copy.try_number)
    end
    copy.add_curator_vars curator_vars
    copy
  end

  def curator_vars_map
    curator_variables.to_h { |each| [ each.name.to_sym, each.value ] }
  end

  def solr_args
    if json_query_params?
      # Solr's JSON Query DSL (https://solr.apache.org/guide/solr/latest/query-guide/json-query-dsl.html)
      # is a JSON POST body, so it parses like ES/searchapi's JSON args, not classic q=...&fq=....
      JsonArgParser.parse(query_params, curator_vars_map)
    else
      SolrArgParser.parse(query_params, curator_vars_map)
    end
  end

  def es_args
    JsonArgParser.parse(query_params, curator_vars_map)
  end

  def os_args
    # Use the JsonArgParser as currently queries are the same
    JsonArgParser.parse(query_params, curator_vars_map)
  end

  def static_args
    # Use the SolrArgParser as that is the only parser that the Static search endpoint knows
    SolrArgParser.parse(query_params, curator_vars_map)
  end

  def vectara_args
    # Use the JsonArgParser as currently queries are the same
    JsonArgParser.parse(query_params, curator_vars_map)
  end

  def algolia_args
    # Use the JsonArgParser as currently queries are the same
    JsonArgParser.parse(query_params, curator_vars_map)
  end

  # This JSON-vs-bare-text split (and the bare-text wrapping below) is mirrored in
  # app/assets/javascripts/controllers/wizardModal.js's validate() function, which has to
  # apply the same rule client-side before a Try exists to call this method on - keep both
  # in sync if this logic changes.
  def searchapi_args
    if json_query_params?
      # Same JSON-vs-bare-text split as #solr_args above, just with a third option (below) for
      # engines - e.g. Vespa - that also accept bare text.
      JsonArgParser.parse(query_params,
                          curator_vars_map)
    elsif bare_query_param.present? && query_params.to_s.match?(/\A\s*[\w.-]+=/)
      SolrArgParser.parse(query_params, curator_vars_map).transform_values do |values|
        values.one? ? values.first : values
      end
    elsif bare_query_param.present?
      # The mapper-based search engine (e.g. Vespa) opted into a bare-text authoring mode -
      # a user typed plain query text (e.g. YQL) straight into the Query Sandbox instead of
      # JSON, so wrap it under that engine's param name and parse it the same way as the
      # JSON case above (reusing JsonArgParser's curator-var substitution).
      JsonArgParser.parse({ bare_query_param => query_params }.to_json,
                          curator_vars_map)
    else
      SolrArgParser.parse(query_params,
                          curator_vars_map)
    end
  end

  def bare_query_param
    search_endpoint&.mapper_based_search_engine&.bare_query_param
  end

  # Public so it can be served on the try's JSON representation (see _try.json.jbuilder),
  # not just used internally by #solr_args/#searchapi_args/#resolved_api_method above.
  def json_query_params?
    query_params.to_s.starts_with?('{')
  end

  # A JSON query_params always POSTs, regardless of how api_method is configured - GET's
  # benefit (a query that reads/shares nicely as a URL) only applies to bare-text authoring,
  # not a JSON structure. A bare-text 'AUTO' passes through unresolved: that's a GET-vs-POST
  # length judgment left to the client (see MapperBasedSearchEngine).
  def resolved_api_method
    return nil if search_endpoint.nil?
    return 'POST' if json_query_params?

    search_endpoint.api_method
  end

  def id_from_field_spec
    # logic is inspired by https://github.com/o19s/splainer-search/blob/main/services/fieldSpecSvc.js

    # rubocop:disable Style/IfUnlessModifier
    # rubocop:disable Style/MultipleComparison
    # rubocop:disable Style/Next
    # rubocop:disable Style/SoleNestedConditional
    if 'id' == field_spec || '_id' == field_spec
      return field_spec
    end

    field_specs = field_spec.split(/[\s,]+/)
    field_specs.each do |fs|
      if 'id' == fs || '_id' == fs
        return fs
      end

      type_and_field = fs.split(':')
      if 2 == type_and_field.length
        if 'id' == type_and_field[0]
          return type_and_field[1]
        end
      end
    end
    # rubocop:enable Style/IfUnlessModifier
    # rubocop:enable Style/MultipleComparison
    # rubocop:enable Style/Next
    # rubocop:enable Style/SoleNestedConditional
  end

  def index_name_from_search_url
    # NOTE: currently all supported engines have the index name as second to last element, refactor when this changes
    case search_endpoint.search_engine
    when 'solr', 'es', 'os'
      search_endpoint.endpoint_url.split('/')[-2]
    end
  end

  private

  def normalize_options value
    if value.is_a?(String)
      begin
        JSON.parse(value)
      rescue JSON::ParserError
        {}
      end
    else
      value.present? ? value.to_hash : {}
    end
  end

  def set_defaults
    self.try_number = 1 if try_number.blank?
    self.name = "Try #{try_number}" if name.blank?
    self.number_of_rows = 10 if number_of_rows.blank?
  end
end
