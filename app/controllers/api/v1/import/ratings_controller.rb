# frozen_string_literal: true

module Api
  module V1
    module Import
      class RatingsController < Api::ApiController
        class MalformedLtrLine < StandardError; end
        class MalformedRre < StandardError; end

        RRE_DOCUMENTS_SHAPE = 'RRE relevant documents are not arrays of document ids or {"gain": N} objects'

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

        # Reads an RRE ratings file the way RRE's Engine does: topics and query_groups
        # are optional levels, and a group's relevant_documents apply to any of its
        # queries that do not define their own.
        def ratings_from_rre
          begin
            rre_json = JSON.parse(params[:rre_json].to_s)
          rescue JSON::ParserError
            raise MalformedRre, 'RRE file is not valid JSON'
          end
          raise MalformedRre, 'RRE file has no queries' unless rre_json.is_a?(Hash)

          placeholder = rre_json['query_placeholder'] || '$query'
          rre_children(rre_json, 'topics').flat_map do |topic|
            rre_children(topic, 'query_groups').flat_map do |group|
              queries = group['queries']
              raise MalformedRre, 'RRE file has no queries' unless queries.is_a?(Array)

              queries.flat_map do |rre_query|
                ratings_from_one_rre_query(rre_query, group['relevant_documents'], placeholder)
              end
            end
          end
        end

        # Like RRE's Engine#all: when a level is missing, the node itself is its only child.
        def rre_children node, key
          return [ node ] unless node.key?(key)

          children = node[key]
          raise MalformedRre, "RRE #{key} is not an array of objects" unless children.is_a?(Array) && children.all?(Hash)

          children
        end

        def ratings_from_one_rre_query rre_query, group_documents, placeholder
          raise MalformedRre, 'RRE query is not an object' unless rre_query.is_a?(Hash)

          query_text = rre_placeholder_query(rre_query, placeholder)
          documents = rre_query['relevant_documents'] || group_documents
          # No key (or null) still records the query. An empty group adds no rows.
          return [ { query_text: query_text, doc_id: nil, rating: nil } ] if documents.nil?
          raise MalformedRre, RRE_DOCUMENTS_SHAPE unless documents.is_a?(Hash)

          documents.flat_map do |key, value|
            rre_document_ratings(query_text, key, value)
          end
        end

        # RRE accepts two shapes, see Engine#relevantDocuments:
        #   rating => [doc ids]                  e.g. { "3": ["1", "2"] }
        #   doc id => { "gain" | "rating": N }   e.g. { "1": { "gain": 3 } }, which Quepid exports
        def rre_document_ratings query_text, key, value
          case value
          when Array
            value.map { |doc_id| { query_text: query_text, doc_id: doc_id, rating: key } }
          when Hash
            gain = value.key?('gain') ? value['gain'] : value['rating']
            raise MalformedRre, RRE_DOCUMENTS_SHAPE if gain.nil?

            [ { query_text: query_text, doc_id: key, rating: gain } ]
          else
            raise MalformedRre, RRE_DOCUMENTS_SHAPE
          end
        end

        def rre_placeholder_query rre_query, placeholder
          placeholders = rre_query['placeholders']
          raise MalformedRre, "RRE query has no #{placeholder} placeholder" unless placeholders.is_a?(Hash) && placeholders.key?(placeholder)

          placeholders[placeholder]
        end
      end
    end
  end
end
