# frozen_string_literal: true

# Which loading of the documents the indexing status is about: a new one can start while an earlier one, in another tab or
# job, still reports, and those reports must not be taken for the new one's.
class AddIndexingRunToCaseToDatasets < ActiveRecord::Migration[8.1]
  def change
    add_column :case_to_datasets, :indexing_run, :string, limit: 36
  end
end
