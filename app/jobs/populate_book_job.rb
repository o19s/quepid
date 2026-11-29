# frozen_string_literal: true

class PopulateBookJob < ApplicationJob
  queue_as :bulk_processing

  # NOTE: Duplicate prevention is handled on the client side in utils/book_sync.js, which
  # maintains a cache of already-synced query-doc pairs and only sends new ones.
  # Each automatic sync submits all new pairs in one queued payload.
  #
  # The client-side cache is reset on page reload though, so a case reloaded
  # mid-sync (or opened in multiple tabs) can still queue several full syncs
  # for the same book. Guard against that here: only one sync per book may be
  # queued/running at a time, and duration must comfortably exceed the
  # longest observed sync (large books can take 10+ minutes).
  limits_concurrency to:          1,
                     key:         ->(book, _kase, _blob) { "book_#{book.id}" },
                     duration:    30.minutes,
                     on_conflict: :discard

  # Finds the in-flight (not finished, not failed) SolidQueue rows for this
  # job class that populate the given book, from any case. A sync that fails,
  # or whose worker dies, drops out of this on its own, so it can't leave the
  # book locked the way a hand-cleared marker column could.
  def self.active_for_book book
    book_gid = book.to_global_id.to_s
    SolidQueue::Job
      .where(class_name: name, finished_at: nil)
      .where.missing(:failed_execution)
      .where('arguments LIKE ?', "%#{book_gid}%")
      .select { |job| argument_gids(job).include?(book_gid) }
  end

  # Whether a sync for the book is queued, waiting on its concurrency limit or running.
  def self.populating? book
    active_for_book(book).any?
  end

  # The in-flight rows for the given book + case. Mirrors
  # RunJudgeJudyJob.active_for - the Linked Cases card uses this to pulse a
  # case's "sends pairs" arrow while its Case -> Book sync is actively running.
  def self.active_for book, kase
    kase_gid = kase.to_global_id.to_s
    active_for_book(book).select { |job| argument_gids(job).include?(kase_gid) }
  end

  def self.actively_populating? book, kase
    active_for(book, kase).any?
  end

  # LIKE narrows the rows; matching the GlobalIDs exactly keeps Book/1 from also matching Book/10.
  def self.argument_gids job
    (job.arguments['arguments'] || []).filter_map { |arg| arg['_aj_globalid'] if arg.is_a?(Hash) }
  end
  private_class_method :argument_gids

  def perform book, kase, blob
    # Using Rails' bulk insert methods for better performance.

    BroadcastLinkedCasesJob.perform_later(book)
    DeferredPayload.consume(blob) do |params|
      book.query_doc_pairs.empty?

      total = params[:query_doc_pairs].size
      counter = total
      progress = ProgressBroadcaster.new(book, total)
      params[:query_doc_pairs].each do |pair|
        counter -= 1
        query = kase.queries.find_by(query_text: pair[:query_text])
        query_doc_pair = pair_for_population(book, pair, query)
        query_doc_pair.position = pair[:position]
        query_doc_pair.document_fields = pair[:document_fields].to_json

        if query # the query may no longer exist in the case

          query_doc_pair.information_need = query.information_need
          query_doc_pair.notes = query.notes
          # Everything but the vectorisation keys (Query::VECTOR_OPTION_KEYS). A book keeps
          # query options once per query/doc pair, so a vector would be copied onto every
          # rated doc of the query (10 docs x ~40 KB for a 3072-dim one), and nothing reads
          # vectors from a book: a case is vectorised with its own embedder, so a vector
          # coming back from the book could be from a different one anyway.
          # TODO: store query-level data (options, information need, notes) in the book
          # once per query rather than on every query/doc pair; that is the proper fix.
          query_doc_pair.options = query.options.nil? ? nil : query.options_hash.except(*Query::VECTOR_OPTION_KEYS)

          # At one time we copied ratings over to the judgements based on your user_id
          # however what do you do when you change the rating as a individual and then do it.
          # We also have a JudgementFromRatingJob that does it as it happens when you call the ratings_controller.rb

          # if pair[:rating]
          #   rating = query.ratings.find_by(doc_id: query_doc_pair.doc_id)

          #   # we are smart and just look up the correct user id from rating.user_id via the database, no API data needed.
          #   if rating.user_id
          #     judgement = query_doc_pair.judgements.find_or_create_by user_id: rating.user_id
          #     judgement.rating = pair[:rating]
          #     # judgement.user = User.find(pair[:user_id]) # rating.user
          #     judgement.save!
          #   end
          # end
        end

        # Saved whether or not the query is still in the case, so a pair for a deleted query keeps its
        # new position and fields too; a book save at the end used to persist those through
        # autosave, by accident. Skipped when nothing changed, so the database isn't overloaded.
        if query_doc_pair.changed?
          # Rails.logger.info "Changes detected for QueryDocPair #{query_doc_pair.id} (#{query_doc_pair.query_text}/#{query_doc_pair.doc_id}):"
          # Rails.logger.info "  Changed attributes: #{query_doc_pair.changed.join(', ')}"

          # # Show detailed changes with before/after values
          # Rails.logger.info "  Changes details:"
          # query_doc_pair.changes.each do |attribute, changes|
          #   old_value, new_value = changes
          #   Rails.logger.info "    #{attribute}: #{old_value.inspect} → #{new_value.inspect}"
          # end

          query_doc_pair.save!
        end

        progress.advance(counter, query_doc_pair)
        BroadcastLinkedCasesJob.perform_later(book) if (counter % 25).zero?
      end

      fix_duplicate_positions book

      BroadcastLinkedCasesJob.perform_later(book)
    end
  end

  def pair_for_population book, pair, query
    attributes = { query_text: pair[:query_text], doc_id: pair[:doc_id] }
    query ? book.find_or_initialize_query_doc_pair(**attributes) : book.find_or_create_query_doc_pair(**attributes)
  end

  def fix_duplicate_positions book
    duplicates = book.query_doc_pairs.group(:query_text, :position)
      .having('COUNT(*) > 1')
      .select(:query_text, :position)

    duplicates.each do |duplicate|
      pairs = book.query_doc_pairs.where(query_text: duplicate.query_text,
                                         position:   duplicate.position)
        .order(updated_at: :desc)

      # Skip the first (newest) one and clear position field for the rest
      pairs.offset(1).update_all(position: nil)
    end
  end
  # rubocop:enable Rails/SkipsModelValidations
end
