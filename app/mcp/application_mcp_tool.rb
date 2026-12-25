# frozen_string_literal: true

# Base of the MCP tools in app/mcp/tools/. Every lookup goes through the same
# *_involved_with scopes as the REST API, so a tool only reaches what the API key's
# owner could reach in Quepid. Tools answer with JSON text.
class ApplicationMCPTool < ActionMCP::Tool
  abstract!

  DEFAULT_LIMIT = 100
  MAX_LIMIT     = 1000

  # Raise it with a message for the client. Any other exception reaches the client
  # only as "An unexpected error occurred." (and is reported to Rails.error).
  class Error < StandardError; end

  around_perform :report_errors
  around_perform :with_ahoy_tracker

  def self.limit_property label = nil
    property :limit, type: 'integer', description: "#{label}default #{DEFAULT_LIMIT}, at most #{MAX_LIMIT}"
  end

  # Keyset paging by id: pass the last id of the previous page as after_id.
  def self.keyset_paged
    property :after_id, type: 'integer', default: 0
    limit_property
  end

  private

  def report_errors
    yield
  rescue Error => e
    report_error e.message
  rescue ActiveRecord::RecordInvalid => e
    report_error e.record.errors.full_messages.to_sentence
  end

  def respond json
    render text: json.to_json
  end

  def capped_limit
    (limit || DEFAULT_LIMIT).clamp(1, MAX_LIMIT)
  end

  def keyset_page scope
    scope.where(id: (after_id + 1)..).order(:id).limit(capped_limit)
  end

  def find_case case_id
    current_user.cases_involved_with.find_by(id: case_id) or raise Error, "Case #{case_id} not found"
  end

  def find_try kase, try_number
    number = try_number || kase.last_try_number
    kase.tries.find_by(try_number: number) or raise Error, "Try #{number} not found in case #{kase.id}"
  end

  def find_book book_id
    current_user.books_involved_with.find_by(id: book_id) or raise Error, "Book #{book_id} not found"
  end

  def find_query query_id
    visible_queries.find_by(id: query_id) or raise Error, "Query #{query_id} not found"
  end

  def find_scorer scorer_id
    current_user.scorers_involved_with.find_by(id: scorer_id) or raise Error, "Scorer #{scorer_id} not found"
  end

  def find_team team_id
    current_user.teams.find_by(id: team_id) or raise Error, "Team #{team_id} not found"
  end

  def find_snapshot snapshot_id
    Snapshot.where(case_id: visible_case_ids).find_by(id: snapshot_id) or
      raise Error, "Snapshot #{snapshot_id} not found"
  end

  # Only an endpoint the user can already see (or made with create_search_endpoint, as the REST API allows).
  def find_search_endpoint endpoint_id
    current_user.search_endpoints_involved_with.find_by(id: endpoint_id) or
      raise Error, "Search endpoint #{endpoint_id} not found"
  end

  def visible_queries
    Query.where(case_id: visible_case_ids)
  end

  def visible_case_ids
    current_user.cases_involved_with.select(:id)
  end

  # Analytics::Tracker records through the Ahoy tracker that Ahoy's controller hook
  # puts in Ahoy.instance. MCP requests skip that hook, so every tool runs with one built
  # from the request (`mcp: true` skips bot filtering, see config/initializers/ahoy.rb).
  def with_ahoy_tracker
    previous = Ahoy.instance
    Ahoy.instance = Ahoy::Tracker.new(request: current_gateway.request, user: current_user, mcp: true)
    yield
  ensure
    Ahoy.instance = previous
  end

  def case_json kase
    kase.as_json(only: [ :id, :case_name, :scorer_id, :book_id, :owner_id, :archived, :nightly,
                         :last_try_number, :created_at, :updated_at ])
  end

  def query_json query
    query.as_json(only: [ :id, :case_id, :query_text, :information_need, :notes, :options,
                          :created_at, :updated_at ])
  end

  def book_json book, *extra
    book.as_json(only: [ :id, :name, :owner_id, :scale, :scale_with_labels, :scoring_guidelines,
                         :support_implicit_judgements, :show_rank, :archived, :created_at, :updated_at, *extra ])
  end

  def scorer_json scorer, code: false
    scorer.as_json(only: [ :id, :name, :scale, :scale_with_labels, :communal, :owner_id, :updated_at,
                           *(code ? [ :code ] : []) ])
  end

  def rating_json rating
    rating.as_json(only: [ :id, :query_id, :doc_id, :rating, :user_id, :updated_at ])
  end

  # parent_number: pass it when listing many tries, to skip a parent lookup per try.
  def try_json try, parent_number = try.parent&.try_number
    try.as_json(only: [ :id, :try_number, :name, :case_id, :search_endpoint_id, :query_params, :field_spec,
                        :number_of_rows, :escape_query, :created_at ])
      .merge('parent_try_number' => parent_number, 'curator_vars' => try.curator_vars_map)
  end

  # No credentials, headers, mapper code or options: those stay in the Quepid UI.
  def search_endpoint_json endpoint
    endpoint.as_json(only: [ :id, :name, :search_engine, :endpoint_url, :api_method, :proxy_requests,
                             :owner_id, :archived ])
  end
end
