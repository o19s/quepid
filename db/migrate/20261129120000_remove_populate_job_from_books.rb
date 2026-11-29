# frozen_string_literal: true

# Whether a book is being populated now comes from Solid Queue (PopulateBookJob.populating?),
# so a sync that fails or is lost no longer leaves a marker that locks the book.
class RemovePopulateJobFromBooks < ActiveRecord::Migration[8.1]
  def change
    remove_column :books, :populate_job, :string
  end
end
