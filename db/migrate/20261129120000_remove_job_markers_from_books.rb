# frozen_string_literal: true

# Whether a book is being populated, exported or imported now comes from Solid Queue
# (BookJobTracking), so a job that fails or is lost no longer leaves a marker that keeps the
# book "in progress". The import marker was written but never read.
class RemoveJobMarkersFromBooks < ActiveRecord::Migration[8.1]
  def change
    change_table :books, bulk: true do |t|
      t.remove :populate_job, type: :string
      t.remove :export_job, type: :string
      t.remove :import_job, type: :string
    end
  end
end
