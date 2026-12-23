# frozen_string_literal: true

module Api
  module V1
    module Import
      module Queries
        class InformationNeedsController < Api::ApiController
          before_action :set_case

          def create
            # https://github.com/usahg/csv_upload_rails/blob/master/app/controllers/location_controller.rb#L17
            # why importing csv within upload method and not in controller class?
            # it saves memory on the server, if csv is imported in the controller class-
            # everytime any controller method is called an import will be called
            # but, as below, if csv is imported inside upload method, everytime there is a controller call-
            # for "this specific" methods, csv will be imported / required
            require 'csv'

            text = params[:csv_text]
            create_queries = deserialize_bool_param(params[:create_queries])

            csv_data = CSV.parse(text, liberal_parsing: true, skip_blanks: true)
            # The browser trims every field before it accepts the file, then
            # posts the raw text. Keep the same trimming here so a space after
            # a comma does not miss the header or look up a different query.
            headers = csv_data.shift.map { |header| header.to_s.strip }
            string_data = csv_data.map { |row| row.map { |cell| cell.to_s.strip } }
            data = string_data.map { |row| Hash[*headers.zip(row).flatten] }

            missing_queries = []

            data.each do |query_input|
              missing_queries << query_input['query'] unless Query.exists?({ query_text: query_input['query'],
                                                                             case:       @case })
            end

            if create_queries # if we are creating queries, then go ahead and create the missing ones.
              create_missing_queries(missing_queries)
              missing_queries.clear
            end

            if missing_queries.empty?
              data.each do |query_input|
                query = Query.find_by({ query_text: query_input['query'], case: @case })
                query.information_need = query_input['information_need']
                query.save
              end
              render json: { message: 'Success!' }, status: :ok
            else
              render json:   { message: "Didn't find #{'this'.pluralize(missing_queries.count)} #{'query'.pluralize(missing_queries.count)} for the case: #{missing_queries.to_sentence}" },
                     status: :unprocessable_content
            end
          end

          private

          def create_missing_queries query_texts
            query_texts.each do |query_text|
              Query.create! query_text: query_text, case: @case
            end
            VectorizeCaseQueriesJob.enqueue_for(@case) if query_texts.any?
          end
        end
      end
    end
  end
end
