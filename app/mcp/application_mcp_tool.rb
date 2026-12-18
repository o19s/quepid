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
    Snapshot.where(case_id: current_user.cases_involved_with.select(:id)).find_by(id: snapshot_id) or
      raise Error, "Snapshot #{snapshot_id} not found"
  end

  def visible_queries
    Query.where(case_id: current_user.cases_involved_with.select(:id))
  end

  # Analytics::Tracker records through the Ahoy tracker that Ahoy's controller hook
  # puts in Ahoy.instance. MCP requests skip that hook, so build one from the request
  # (`mcp: true` skips bot filtering, see config/initializers/ahoy.rb).
  def track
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

  def book_json book
    book.as_json(only: [ :id, :name, :owner_id, :scale, :scale_with_labels, :scoring_guidelines,
                         :support_implicit_judgements, :show_rank, :archived, :created_at, :updated_at ])
  end

  def try_json try
    try.as_json(only: [ :id, :try_number, :name, :case_id, :search_endpoint_id, :query_params, :field_spec,
                        :number_of_rows, :escape_query, :created_at ])
      .merge('parent_try_number' => try.parent&.try_number, 'curator_vars' => try.curator_vars_map)
  end

  # No credentials, headers, mapper code or options: those stay in the Quepid UI.
  def search_endpoint_json endpoint
    endpoint.as_json(only: [ :id, :name, :search_engine, :endpoint_url, :api_method, :proxy_requests,
                             :owner_id, :archived ])
  end
end
