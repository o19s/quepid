# frozen_string_literal: true

module SearchEndpointsHelper
  # Marks an endpoint whose engine an administrator has turned off (Admin > Search Engines).
  def search_engine_turned_off_badge search_endpoint
    return if search_endpoint.search_engine_enabled?

    tag.span('Turned off', class: 'badge bg-warning text-dark', title: SearchEngine::TURNED_OFF_MESSAGE)
  end
end
