# frozen_string_literal: true

require 'test_helper'

class ImportBookJobTest < ActiveJob::TestCase
  let(:book) { books(:empty_book) }
  let(:user) { users(:random) }

  def attach_import_file book, data
    serialized_data = Marshal.dump(data)
    compressed_data = Zlib::Deflate.deflate(serialized_data)

    book.import_file.attach(
      io:           StringIO.new(compressed_data),
      filename:     "book_import_#{book.id}.bin.zip",
      content_type: 'application/zip'
    )
    book.save!
  end

  describe 'importing a book from an uploaded file' do
    test 'processes the marshalled data, creating query_doc_pairs and judgements' do
      test_data = {
        name:              'Imported Book',
        scale:             '0,1',
        scale_with_labels: '{"0": "Not Relevant", "1": "Relevant"}',
        query_doc_pairs:   [
          {
            query_text:      'imported query',
            doc_id:          'doc_1',
            position:        0,
            document_fields: { title: 'Doc 1' },
            judgements:      [
              { user_email: user.email, rating: 1 }
            ],
          }
        ],
      }

      attach_import_file book, test_data

      assert_difference 'book.query_doc_pairs.count', 1 do
        ImportBookJob.perform_now user, book
      end

      book.reload
      assert_equal 'Imported Book', book.name
      assert_equal users(:doug), book.owner

      query_doc_pair = book.query_doc_pairs.find_by(query_text: 'imported query', doc_id: 'doc_1')
      assert_not_nil query_doc_pair
      assert_equal 1, query_doc_pair.judgements.count
      assert_equal 1, query_doc_pair.judgements.first.rating

      # the uploaded file is purged once the import finishes
      assert_not book.import_file.attached?
    end

    test 'assigns an ownerless book to the importing user' do
      ownerless_book = Book.create!(name: 'Ownerless Book', scale: '0,1')
      test_data = {
        name:  'Imported Ownerless Book',
        scale: '0,1',
      }

      attach_import_file ownerless_book, test_data

      ImportBookJob.perform_now user, ownerless_book

      assert_equal user, ownerless_book.reload.owner
    end

    test 'keeps the payload for a retry when no judgements are saved' do
      attach_import_file book, { judgements: [ { query_doc_pair_id: 999_999, rating: 1 } ] }

      error = assert_raises ActiveRecord::RecordInvalid do
        ImportBookJob.perform_now user, book
      end

      assert_includes error.message, 'No judgements could be imported'
      assert_predicate book.reload.import_file, :attached?
    end

    test 'handles data with no query_doc_pairs without error' do
      test_data = {
        name:  'Book With No Pairs',
        scale: '0,1',
      }

      attach_import_file book, test_data

      assert_no_difference 'QueryDocPair.count' do
        ImportBookJob.perform_now user, book
      end

      book.reload
      assert_equal 'Book With No Pairs', book.name
      assert_not book.import_file.attached?
    end
  end

  describe 'knowing whether a book is being imported' do
    test 'a queued import counts until it fails' do
      assert_not ImportBookJob.importing?(book)

      job = queued_solid_queue_job ImportBookJob, user, book
      assert ImportBookJob.importing?(book)

      job.failed_with(ActiveRecord::RecordInvalid.new(book))
      assert_not ImportBookJob.importing?(book)
    end
  end
end
