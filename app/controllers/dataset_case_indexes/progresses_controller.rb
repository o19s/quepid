# frozen_string_literal: true

module DatasetCaseIndexes
  # How far the browser has got in loading a case's documents into its index, for the Dataset Cases tab.
  class ProgressesController < ApplicationController
    include DatasetCaseScoped

    # A report of a run that another one has replaced is refused.
    def update
      recorded = @link.record_progress!(run: params[:run], status: params[:status], documents_indexed: params[:documents_indexed], error: params[:error])
      head(recorded.zero? ? :conflict : :no_content)
    end
  end
end
