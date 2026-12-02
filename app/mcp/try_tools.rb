# frozen_string_literal: true

class TryTools < QuepidToolset
  tool :create_try, writes: true, description: 'Create a try that copies a parent try, changing only the given settings' do
    param :case_id, :integer, required: true
    param :parent_try_number, :integer, desc: 'try to copy; default: the latest'
    param :name, :string
    param :query_params, :string, desc: 'query template; #$query## is replaced by each query'
    param :field_spec, :string
    param :number_of_rows, :integer
    param :escape_query, :boolean
    param :search_endpoint_id, :integer, desc: 'an existing search endpoint you can see; default: the parent try\'s'
    param :curator_vars, :object, desc: 'values for ##name## variables, merged onto the parent try\'s'
  end

  def create_try case_id:, parent_try_number: nil, search_endpoint_id: nil, curator_vars: nil, **changes
    kase = find_case(case_id)
    parent = kase.tries.find_by(try_number: parent_try_number || kase.last_try_number) or
      raise "Try #{parent_try_number} not found in case #{case_id}"
    # Only an endpoint the user can already see (or made with create_search_endpoint, as the REST API allows).
    if search_endpoint_id
      endpoint = current_user.search_endpoints_involved_with.find_by(id: search_endpoint_id)
      raise "Search endpoint #{search_endpoint_id} not found" if endpoint.nil?

      changes[:search_endpoint] = endpoint
    end

    try = parent.copy_with(changes, curator_vars: parent.curator_vars_map.merge((curator_vars || {}).to_h.symbolize_keys))
    track { Analytics::Tracker.track_try_saved_event current_user, try }
    json = try.as_json(only: [ :id, :try_number, :name, :case_id, :search_endpoint_id, :query_params, :field_spec,
                               :number_of_rows, :escape_query, :ancestry ])
    json.merge(curator_vars: try.curator_vars_map)
  rescue ActiveRecord::RecordInvalid => e
    raise e.record.errors.full_messages.to_sentence
  end

  tool :run_case_evaluation,
       writes:      true,
       description: 'Run every query of a case against a try in the background, storing a scored snapshot' do
    param :case_id, :integer, required: true
    param :try_number, :integer, desc: 'default: the latest try'
  end

  def run_case_evaluation case_id:, try_number: nil
    kase = find_case(case_id)
    try = kase.tries.find_by(try_number: try_number || kase.last_try_number) or
      raise "Try #{try_number} not found in case #{case_id}"

    last_snapshot_id = kase.snapshots.maximum(:id) || 0
    RunCaseEvaluationJob.perform_later kase, try, user: current_user
    { case_id: kase.id, try_id: try.id, try_number: try.try_number, queued: true,
      poll: "snapshot $match {case: #{kase.id}, try: #{try.id}, id: {$gt: #{last_snapshot_id}}}, " \
            '$sort {id: -1}, $limit 1; done when its name is "Fetch [COMPLETED]"' }
  end
end
