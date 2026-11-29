# frozen_string_literal: true

require 'test_helper'

class PopulateBookJobTest < ActiveJob::TestCase
  # The core of the logic for these tests is in the populate_controller_test.rb file!
  let(:book) { books(:james_bond_movies) }
  let(:judge_judy) { users(:judge_judy) }
  let(:acase) { cases(:case_with_book) }

  describe 'knowing whether a book is being populated' do
    test 'a queued sync counts, for its own book only' do
      assert_not PopulateBookJob.populating?(book)

      queued_solid_queue_job PopulateBookJob, book, acase, nil

      assert PopulateBookJob.populating?(book)
      assert_not PopulateBookJob.populating?(books(:book_of_star_wars_judgements))
    end

    test 'a book id that only prefixes another does not match' do
      # Book/1 must not match a sync for Book/10, which the LIKE pre-filter alone would allow.
      longer_gid = "#{book.to_global_id}0"
      SolidQueue::Job.create!(class_name: 'PopulateBookJob', queue_name: 'bulk_processing',
                              arguments: { 'arguments' => [ { '_aj_globalid' => longer_gid },
                                                            { '_aj_globalid' => acase.to_global_id.to_s }, nil ] })

      assert_not PopulateBookJob.populating?(book)
    end

    test 'a failed sync frees the book' do
      queued_solid_queue_job(PopulateBookJob, book, acase, nil).failed_with(RuntimeError.new('worker died'))

      assert_not PopulateBookJob.populating?(book)
    end

    test 'a finished sync frees the book' do
      queued_solid_queue_job(PopulateBookJob, book, acase, nil).update!(finished_at: Time.current)

      assert_not PopulateBookJob.populating?(book)
    end

    test 'active_for still narrows to the case doing the populating' do
      queued_solid_queue_job PopulateBookJob, book, acase, nil

      assert PopulateBookJob.actively_populating?(book, acase)
      assert_not PopulateBookJob.actively_populating?(book, cases(:random_case))
    end
  end

  describe 'populating an existing book' do
    test 'copies query options into the book without the vectors' do
      acase.queries.create!(query_text: 'vector query', options: {
        'boost' => 2, 'query_vec' => [ 0.1 ], 'query_vec_meta' => { 'embedder_id' => 1 }, 'query_vec_error' => { 'message' => 'x' }
      })
      blob = DeferredPayload.stash!({ query_doc_pairs: [
                                      { query_text: 'vector query', doc_id: 'doc_1', position: 0, document_fields: { title: 'Doc' } }
                                    ] }, filename: 'populate_vectors.bin.zip')

      PopulateBookJob.perform_now(book, acase, blob)

      pair = book.query_doc_pairs.find_by(query_text: 'vector query')
      assert_equal({ 'boost' => 2 }, pair.options)
    end

    test 'incremental sync at original result positions retains earlier document ranks' do
      acase.queries.create!(query_text: 'incremental query')
      book.query_doc_pairs.create!(query_text: 'incremental query', doc_id: 'doc_a', position: 1,
                                   document_fields: { title: 'A' })
      blob = DeferredPayload.stash!({ query_doc_pairs: [
                                      { query_text: 'incremental query', doc_id: 'doc_b', position: 2, document_fields: { title: 'B' } },
                                      { query_text: 'incremental query', doc_id: 'doc_c', position: 3, document_fields: { title: 'C' } }
                                    ] }, filename: 'incremental_positions.bin.zip')

      PopulateBookJob.perform_now(book, acase, blob)

      assert_equal [ [ 'doc_a', 1 ], [ 'doc_b', 2 ], [ 'doc_c', 3 ] ],
                   book.query_doc_pairs.where(query_text: 'incremental query').order(:doc_id).pluck(:doc_id, :position)
    end

    test 'ensure that position value is unique per query' do
      # Position is only persisted mid-loop when the query still exists on the
      # case (see PopulateBookJob#perform); fix_duplicate_positions runs before
      # the job's final book.save, so a matching query is required here for the
      # duplicate positions to actually be on disk when dedup runs.
      acase.queries.create!(query_text: 'duplicate query')

      test_data = {
        query_doc_pairs: [
          {
            query_text:      'duplicate query',
            doc_id:          'doc_1',
            position:        0,
            document_fields: { title: 'Doc 1' },
          },
          {
            query_text:      'duplicate query',
            doc_id:          'doc_2',
            position:        0,
            document_fields: { title: 'Doc 2' },
          }
        ],
      }

      serialized_data = Marshal.dump(test_data)
      compressed_data = Zlib::Deflate.deflate(serialized_data)

      blob = ActiveStorage::Blob.create_and_upload!(
        io:           StringIO.new(compressed_data),
        filename:     "test_populate_dup_#{book.id}.bin.zip",
        content_type: 'application/zip'
      )

      PopulateBookJob.perform_now(book, acase, blob)

      pairs = book.query_doc_pairs.where(query_text: 'duplicate query').order(:doc_id)
      assert_equal 2, pairs.length

      positions = pairs.map(&:position)
      assert_equal [ 0 ], positions.compact
      assert_includes positions, nil
    end

    test 'processes data from a blob' do
      # Create sample data
      test_data = {
        query_doc_pairs: [
          {
            query_text:      'test query',
            doc_id:          'test_doc_1',
            position:        0,
            document_fields: {
              title: 'Test Document 1',
              year:  '2023',
            },
          }
        ],
      }

      serialized_data = Marshal.dump(test_data)
      compressed_data = Zlib::Deflate.deflate(serialized_data)

      # Create a blob
      blob = ActiveStorage::Blob.create_and_upload!(
        io:           StringIO.new(compressed_data),
        filename:     "test_populate_#{book.id}.bin.zip",
        content_type: 'application/zip'
      )

      # Run the job
      assert_difference 'book.query_doc_pairs.count', 1 do
        PopulateBookJob.perform_now(book, acase, blob)
      end

      # Verify the query doc pair was created with the correct data
      query_doc_pair = book.query_doc_pairs.find_by(query_text: 'test query', doc_id: 'test_doc_1')
      assert_not_nil query_doc_pair
      assert_equal 0, query_doc_pair.position
      assert_equal({ 'title' => 'Test Document 1', 'year' => '2023' }, query_doc_pair.document_fields)

      # Verify the blob was purged
      assert_raise(ActiveStorage::FileNotFoundError) { blob.download }
    end
  end
end
