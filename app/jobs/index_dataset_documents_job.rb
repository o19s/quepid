# frozen_string_literal: true

# Indexes the documents of a case made from a dataset into the index that was just created on a search endpoint (see
# DatasetCaseIndexesController). The progress is on the case's link to the dataset, for the Dataset Cases tab.
class IndexDatasetDocumentsJob < ApplicationJob
  queue_as :bulk_processing

  # run is what CaseToDataset#start_indexing! gave for this loading. When another one has started since, there is nothing to do.
  def perform link, endpoint, index_name, run
    @link = link
    @run = run
    @indexed = 0
    return if record('indexing').zero?

    entry = DatasetCatalog.find(link.dataset.key)
    documents = DatasetDocuments.canonical(entry, link.case)
    result = DatasetIndex::Indexer.new(endpoint, index_name).index(documents) do |count|
      @indexed = count
      record('indexing')
    end
    finish(result)
  rescue DatasetIndex::Error, WandsData::Error => e
    # The endpoint said no, or could not be reached: say so on the link, there is nothing to retry blindly.
    record('failed', e.message)
  rescue StandardError => e
    record('failed', e.message)
    raise
  end

  private

  def finish result
    @indexed = result.indexed
    return record('done') if result.failed.zero?

    record('failed', "#{result.failed} of #{result.indexed + result.failed} documents were refused, the first because: #{result.first_error}")
  end

  def record status, error = nil
    @link.record_progress!(run: @run, status: status, documents_indexed: @indexed, error: error)
  end
end
