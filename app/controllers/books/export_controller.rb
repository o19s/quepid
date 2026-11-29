# frozen_string_literal: true

require 'open-uri'
require 'json'

module Books
  class ExportController < ApplicationController
    before_action :set_book

    def update
      message = nil

      if ExportBookJob.exporting?(@book)
        message = 'Currently exporting book as file.'
      else
        @book.export_file.purge
        ExportBookJob.perform_later(@book)
        message = 'Queued up export of book as file.'
      end

      redirect_to export_book_path(@book), notice: message, status: :see_other
    end
  end
end
