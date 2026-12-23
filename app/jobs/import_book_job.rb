# frozen_string_literal: true

class ImportBookJob < ApplicationJob
  include BookJobTracking

  queue_as :bulk_processing

  # Whether an import into the book is queued or running.
  def self.importing? book
    in_flight_for?(book)
  end

  def perform user, book
    options = {}

    DeferredPayload.consume(book.import_file) do |params|
      service = ::BookImporter.new book, user, params, options
      raise ActiveRecord::RecordInvalid, book unless service.import
    end
  end
end
