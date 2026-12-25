# frozen_string_literal: true

module Api
  module V1
    module Clone
      class TriesController < Api::ApiController
        before_action :set_case
        before_action :set_try, only: [ :create ]

        def create
          @new_try = @try.copy_with
          Analytics::Tracker.track_try_saved_event current_user, @new_try

          respond_with @new_try, location: -> { api_case_try_path(@case, @new_try) }
        rescue ActiveRecord::RecordInvalid => e
          render json: e.record.errors, status: :bad_request
        end

        private

        def set_try
          @try = @case.tries.find_by!(try_number: params.expect(:try_number))
        end

        def try_params
          params.expect(
            try: [ :name,
                   :field_spec,
                   :query_params,
                   :escape_query,
                   :number_of_rows ]
          )
        end
      end
    end
  end
end
