# frozen_string_literal: true

module Api
  module V1
    module Import
      class RatingsController < Api::ApiController
        class MalformedLtrLine < StandardError; end
        class MalformedRre < StandardError; end

        before_action :set_case

        def create
          file_format = params[:file_format]
          file_format = 'hash' unless params[:file_format]

          clear_queries = deserialize_bool_param(params[:clear_queries])

          begin
            ratings = normalized_ratings(file_format)
          rescue MalformedLtrLine, MalformedRre => e
            render json: { message: "Unable to import ratings. #{e.message}" }, status: :bad_request
            return
          end

          options = {
            format:         :hash,
            force:          true,
            clear_existing: clear_queries,
            show_progress:  false,
          }

          service = RatingsImporter.new @case, ratings, options.merge(user: current_user)

          begin
            service.import
            # RatingsImporter creates any missing queries with insert_all (no callbacks).
            VectorizeCaseQueriesJob.enqueue_for(@case)

            render json: { message: 'Success!' }, status: :ok
          rescue StandardError => e
            Rails.error.report(e)
            render json: { message: 'Unable to import ratings. Please try again.' }, status: :bad_request
          end
        end

        def rating_from_ltr_line ltr_line
          # Pattern: 3 qid:1 # 1370 star trek
          ltr_line = ltr_line.strip
          original_line = ltr_line
          first_chunk = ltr_line.index(' ')
          raise MalformedLtrLine, "Malformed LTR line: #{original_line}" if first_chunk.nil?

          rating = ltr_line[0..first_chunk].strip

          ltr_line = ltr_line[first_chunk..].strip
          second_chunk_begin = ltr_line.index('#')
          raise MalformedLtrLine, "Malformed LTR line: #{original_line}" if second_chunk_begin.nil?

          ltr_line = ltr_line[(second_chunk_begin + 1)..].strip
          second_chunk_end = ltr_line.index(' ')
          raise MalformedLtrLine, "Malformed LTR line: #{original_line}" if second_chunk_end.nil?

          doc_id = ltr_line[0..second_chunk_end].strip

          ltr_line = ltr_line[second_chunk_end..]
          query_text = ltr_line.strip

          rating = {
            query_text: query_text,
            doc_id:     doc_id,
            rating:     rating,
          }
          rating
        end

        private

        def normalized_ratings file_format
          case file_format
          when 'hash'
            # convert from ActionController::Parameters to a Hash, symbolize, and
            # then return just the ratings as an array.
            params.permit(ratings: [ :query_text, :doc_id, :rating ]).to_h.deep_symbolize_keys[:ratings]
          when 'rre'
            ratings_from_rre
          when 'ltr'
            # What do we do about qid? Do we assume that qid is in Quepid already?
            ltr_text = params[:ltr_text]
            ltr_text.split(/\n+/).map { |line| rating_from_ltr_line(line) }
          end
        end

        def ratings_from_rre
          # normalize the RRE ratings format to the default hash format.
          ratings = []
          rre_json = JSON.parse(params[:rre_json])
          queries = rre_json['queries'] if rre_json.is_a?(Hash)
          raise MalformedRre, 'RRE file has no queries' unless queries.is_a?(Array)

          queries.each do |rre_query|
            query_text = rre_query['placeholders']['$query']
            if rre_query['relevant_documents'] # deal with if a query had no rated docs.
              rre_query['relevant_documents'].each do |rating_value, doc_ids|
                doc_ids.each do |doc_id|
                  rating = {
                    query_text: query_text,
                    doc_id:     doc_id,
                    rating:     rating_value,
                  }
                  ratings << rating
                end
              end
            else
              rating = {
                query_text: query_text,
                doc_id:     nil,
                rating:     nil,
              }
              ratings << rating
            end
          end
          ratings
        end
      end
    end
  end
end
