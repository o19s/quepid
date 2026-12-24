# frozen_string_literal: true

require 'test_helper'

class RatingsImporterTest < ActiveSupport::TestCase
  cover 'RatingsImporter*'

  let(:owned_case) { cases(:owned_case) }
  let(:options)    do
    {
      format:         :hash,
      force:          true,
      clear_existing: true,
    }
  end

  describe 'Import ratings' do
    test 'strips white space in values' do
      ratings = [
        { query_text: 'Mexican Food',   doc_id: ' 720784-021190', rating: ' 5' },
        { query_text: 'Mexican Food',   doc_id: ' 843075-031090', rating: ' 6' },
        { query_text: ' Mexican Food ', doc_id: '748785-005680',  rating: ' 2' }
      ]

      ratings_importer = RatingsImporter.new owned_case, ratings, options
      ratings_importer.import
      rating = Rating.find_by(doc_id: '843075-031090')

      assert_not_nil(rating)
      assert_equal 'Mexican Food', rating.query.query_text
    end

    test 'keeps only the last row when a query and document are repeated' do
      query = queries(:import_ratings_query)
      existing = ratings(:import_rating_1)
      rows = [
        { query_text: query.query_text, doc_id: existing.doc_id, rating: '3' },
        { query_text: query.query_text, doc_id: existing.doc_id, rating: existing.rating.to_i.to_s },
        { query_text: 'repeated', doc_id: 'dup-doc', rating: '1' },
        { query_text: 'repeated', doc_id: ' dup-doc ', rating: '4' },
        { query_text: 'repeated', doc_id: 'dup-doc', rating: '' }
      ]
      original_rating = existing.rating

      RatingsImporter.new(query.case, rows, format: :hash, force: true).import

      assert_equal original_rating, existing.reload.rating
      imported = query.case.queries.find_by(query_text: 'repeated').ratings
      assert_equal [ 4 ], imported.map(&:rating)
    end

    test 'treats doc ids that differ only by case as different documents' do
      query = queries(:import_ratings_query)
      upper = query.ratings.create!(doc_id: 'ABC', rating: 1)

      RatingsImporter.new(query.case, [ [ query.query_text, 'abc', '3' ] ], format: :csv, force: true).import

      assert_in_delta 1.0, upper.reload.rating
      lower = query.ratings.where(doc_id: 'abc').sole

      assert_equal 'abc', lower.doc_id
      assert_in_delta 3.0, lower.rating
    end

    test 'strips header row when configured with :drop_header true' do
      ratings = [
        { query_text: 'query_text', doc_id: 'doc_id', rating: 'rating' },
        { query_text: 'Mexican Food2', doc_id: ' 720784-021190', rating: ' 5' },
        { query_text: 'Mexican Food2', doc_id: ' 843075-031090', rating: ' 6' },
        { query_text: 'Mexican Food2', doc_id: '748785-005680', rating: ' 2' }
      ]

      options[:drop_header] = true

      ratings_importer = RatingsImporter.new owned_case, ratings, options
      ratings_importer.import
      owned_case.reload
      assert_nil Query.find_by(case_id: owned_case.id, query_text: 'query_text')
    end

    test 'includes queries with no ratings as queries but no ratings' do
      ratings = [
        { query_text: 'Mexican Food', doc_id: '720784-021190', rating: '5' },
        { query_text: 'Mexican Food', doc_id: '843075-031090', rating: '' },
        { query_text: 'Mexican Food', doc_id: '748785-005680', rating: nil }
      ]

      ratings_importer = RatingsImporter.new owned_case, ratings, options
      ratings_importer.import

      rating = Rating.find_by(doc_id: '720784-021190')
      assert_not_nil rating
      assert_equal 'Mexican Food', rating.query.query_text

      rating = Rating.find_by(doc_id: '843075-031090')
      assert_nil rating
      rating = Rating.find_by(doc_id: '748785-005680')
      assert_nil rating
      query = Query.find_by(case_id: owned_case.id, query_text: 'Mexican Food')
      assert_not_nil query
    end

    test 'includes queries with no ratings and no docs as queries but no ratings' do
      ratings = [
        { query_text: 'Mexican Food', doc_id: '720784-021190', rating: '5' },
        { query_text: 'Mexican Food', doc_id: '', rating: '' },
        { query_text: 'Chinese Food', doc_id: nil, rating: nil }
      ]

      assert_empty owned_case.queries

      ratings_importer = RatingsImporter.new owned_case, ratings, options
      ratings_importer.import

      owned_case.reload
      rating = Rating.find_by(doc_id: '720784-021190')

      assert_not_nil rating
      assert_equal 'Mexican Food', rating.query.query_text

      assert_equal 2, owned_case.queries.size
      query = Query.find_by(case_id: owned_case.id, query_text: 'Chinese Food')
      assert_empty query.ratings

      query = Query.find_by(case_id: owned_case.id, query_text: 'Mexican Food')
      assert_equal 1, query.ratings.size
    end

    test 'converts strings to symbols' do
      ratings = [
        { query_text: 'Mexican Food',   doc_id: ' 920784-021190', rating: ' 5' },
        { query_text: 'Mexican Food',   doc_id: ' 943075-031090', rating: ' 6' },
        { query_text: 'Indian Food ',   doc_id: '948785-005680',  rating: ' 2' }
      ]

      ratings_importer = RatingsImporter.new owned_case, ratings, options
      ratings_importer.import
      owned_case.reload

      rating = Rating.find_by(doc_id: '943075-031090')
      assert_not_nil(rating)

      rating = Rating.find_by(doc_id: '920784-021190')
      assert_not_nil rating
      assert_equal 'Mexican Food', rating.query.query_text

      assert_equal 2, owned_case.queries.size
      query = Query.find_by(case_id: owned_case.id, query_text: 'Indian Food')
      assert_equal 1, query.ratings.size

      query = Query.find_by(case_id: owned_case.id, query_text: 'Mexican Food')
      assert_equal 2, query.ratings.size
    end
  end

  describe 'inserting and preserving ratings' do
    test 'handles when a doc id does not exist in our index, it is still inserted' do
      ratings = [
        { query_text: 'Swedish Food',   doc_id: ' 720784-021190', rating: nil },
        { query_text: 'Swedish Food',   doc_id: 'NON_EXISTANT_DOC_ID', rating: '6' }
      ]

      ratings_importer = RatingsImporter.new owned_case, ratings, options
      ratings_importer.import
      rating = Rating.find_by(doc_id: '720784-021190')
      assert_nil(rating)

      rating = Rating.find_by(doc_id: 'NON_EXISTANT_DOC_ID')
      assert_not_nil(rating)
      assert_equal 'Swedish Food', rating.query.query_text
    end

    test 'preserves existing ratings without force and inserts new ratings' do
      acase = cases(:import_ratings_case)
      query = queries(:import_ratings_query)
      existing = ratings(:import_rating_1)
      rows = [
        { query_text: query.query_text, doc_id: existing.doc_id, rating: 1 },
        { query_text: query.query_text, doc_id: 'new-doc', rating: 0 }
      ]

      assert_difference 'query.ratings.count', 1 do
        RatingsImporter.new(acase, rows, format: :hash).import
      end

      assert_equal 5, existing.reload.rating
      assert_equal 0, query.ratings.find_by!(doc_id: 'new-doc').rating
      assert_equal 5, ratings(:import_rating_2).reload.rating
    end

    test 'rating insertion failure retains clearing query creation and prior rating updates' do
      acase = cases(:import_ratings_case)
      query = queries(:import_ratings_query)
      existing = ratings(:import_rating_1)
      rows = [
        { query_text: query.query_text, doc_id: existing.doc_id, rating: 1 },
        { query_text: 'new query', doc_id: 'new-doc', rating: 2 }
      ]
      failure = ->(*) { raise 'rating insertion failed' }

      original_insert = Rating.method(:insert_all)
      Rating.define_singleton_method(:insert_all, failure)
      assert_raises(RuntimeError) do
        RatingsImporter.new(acase, rows, format: :hash, force: true).import
      end

      assert_equal 1, existing.reload.rating
      assert acase.queries.exists?(query_text: 'new query')
      assert_not Rating.exists?(doc_id: 'new-doc')

      assert_raises(RuntimeError) do
        RatingsImporter.new(acase, rows, format: :hash, clear_existing: true).import
      end

      assert_empty query.ratings.reload
      assert acase.queries.exists?(query.id)
      assert acase.queries.exists?(query_text: 'new query')
    ensure
      Rating.define_singleton_method(:insert_all, original_insert) if original_insert
    end
  end
end
