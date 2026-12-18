# frozen_string_literal: true

require 'zip'
require 'action_controller'

class ExportBookJob < ApplicationJob
  include ActionView::RecordIdentifier
  include BookJobTracking

  queue_as :bulk_processing

  # One export per book at a time. The export API checks exporting? under a row lock, but the
  # web Export button doesn't, and two requests can still both pass the check before either
  # job is queued; this keeps the second from running alongside the first.
  limits_concurrency to:          1,
                     key:         ->(book) { "book_#{book.id}" },
                     duration:    30.minutes,
                     on_conflict: :discard

  # Whether an export of the book is queued or running.
  def self.exporting? book
    in_flight_for?(book)
  end

  def perform book
    broadcast_export_status(book, exporting: true)
    broadcast_progress(book, "Starting to export book #{book.name}", 33)

    json_data = Api::V1::Export::BooksController.renderer.render template: 'api/v1/export/books/show',
                                                                 assigns:  { book: book }

    compressed_data = create_zip_from_json(json_data, "book_export_#{book.id}.json")

    broadcast_progress(book, "JSON exported for  #{book.name}, starting to create file", 66)

    book.export_file.attach(io: compressed_data, filename: "book_export_#{book.id}.json.zip",
                            content_type: 'application/zip')
    # attach only saves at once on an unchanged record, and rendering the export can leave the
    # book reading as changed (a JSON column stored in a different format than Rails writes, as
    # scale_with_labels can be). Save so the attachment is persisted either way.
    book.save!
    broadcast_export_status(book)

    broadcast_progress(book, "Completed exporting book #{book.name}.", 100, export_link: true)
  rescue StandardError
    # Tells the export page now; the failed job also stops counting as in flight.
    broadcast_export_status(book, failed: true)
    broadcast_progress(book, "Exporting book #{book.name} failed.", 100)
    raise
  end

  def broadcast_progress book, message, progress, export_link: false
    ProgressBroadcaster.render(book, partial: 'books/notification',
                                     locals:  { book: book, message: message, progress: progress, export_link: export_link })
  end

  # The job is still in flight while it broadcasts, so it says whether the export is under way
  # rather than letting the partial ask Solid Queue.
  def broadcast_export_status book, exporting: false, failed: false
    Turbo::StreamsChannel.broadcast_replace_to(book, :export, target:  dom_id(book, :export_status),
                                                              partial: 'books/export_status',
                                                              locals:  { book: book, exporting: exporting, failed: failed })
  end

  def create_zip_from_json json_string, filename
    zip_data = Zip::OutputStream.write_buffer do |zipfile|
      zipfile.put_next_entry(filename)
      zipfile.write(json_string)
    end
    zip_data.rewind
    zip_data
  end
end
