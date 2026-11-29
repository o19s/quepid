# frozen_string_literal: true

# Whether a book job is in flight, asked of Solid Queue rather than of a marker column on the
# book. An unfinished, unfailed job counts whether it is waiting, blocked on its concurrency
# limit or running; one that fails, is discarded or loses its worker drops out on its own, so it
# can't leave the book stuck "in progress" the way a column cleared only on success could.
module BookJobTracking
  extend ActiveSupport::Concern

  class_methods do
    # The in-flight Solid Queue rows of this job class with the book among their arguments.
    def active_for_book book
      book_gid = book.to_global_id.to_s
      SolidQueue::Job
        .where(class_name: name, finished_at: nil)
        .where.missing(:failed_execution)
        .where('arguments LIKE ?', "%#{book_gid}%")
        .select { |job| argument_gids(job).include?(book_gid) }
    end

    def in_flight_for? book
      active_for_book(book).any?
    end

    # The GlobalIDs among a job row's arguments. LIKE only narrows the rows; matching the IDs
    # exactly keeps Book/1 from also matching Book/10.
    def argument_gids job
      (job.arguments['arguments'] || []).filter_map { |arg| arg['_aj_globalid'] if arg.is_a?(Hash) }
    end
  end
end
