# frozen_string_literal: true

module Api
  module V1
    module Import
      class RatingsController < Api::ApiController
        class MalformedLtrLine < StandardError; end
        class MalformedRre < StandardError; end

        RRE_DOCUMENTS_SHAPE = 'RRE relevant documents are not arrays of document ids or {"gain": rating} objects'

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
            ratings.concat(ratings_from_one_rre_query(rre_query))
          end
          ratings
        end

        def ratings_from_one_rre_query rre_query
          raise MalformedRre, 'RRE query is not an object' unless rre_query.is_a?(Hash)

          query_text = rre_placeholder_query(rre_query)
          documents = rre_query['relevant_documents']
          # No key (or null) still records the query. An empty group adds no rows.
          return [ { query_text: query_text, doc_id: nil, rating: nil } ] if documents.nil?

          raise MalformedRre, RRE_DOCUMENTS_SHAPE unless documents.is_a?(Hash)

          documents.flat_map do |key, value|
            ratings_from_rre_documents(query_text, key, value)
          end
        end

        def ratings_from_rre_documents query_text, key, value
          # rating => [doc ids], the grouped RRE form.
          return value.map { |doc_id| { query_text: query_text, doc_id: doc_id, rating: key } } if value.is_a?(Array)

          # doc id => { "gain": rating }, the form Quepid's RRE export writes.
          raise MalformedRre, RRE_DOCUMENTS_SHAPE unless value.is_a?(Hash) && value.key?('gain')

          [ { query_text: query_text, doc_id: key, rating: value['gain'] } ]
        end

        def rre_placeholder_query rre_query
          placeholders = rre_query['placeholders']
          raise MalformedRre, 'RRE query has no $query placeholder' unless placeholders.is_a?(Hash) && placeholders.key?('$query')

          placeholders['$query']
        end
      end
    end
  end
end
