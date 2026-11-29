# frozen_string_literal: true

# Helper methods for book-related views
module BooksHelper
  NON_RATING_SEGMENTS = [
    [ :unrateable, 'Unrateable', 'var(--bs-gray-500)' ],
    [ :judge_later, 'Judge later', 'var(--bs-gray-300)' ],
    [ :error, 'Error', 'var(--bs-dark)' ]
  ].freeze

  # The segments of a judge's label bar: one per scale value in the book's scale colours, then
  # unrateable, judge later and failed calls. Empty segments are left out.
  # @param labels [Hash] counts from Book#judge_label_counts
  # @param book [Book]
  # @return [Array<Hash>] name:, count:, percent:, color:
  def judge_label_segments labels, book
    total = labels.values.sum
    return [] unless total.positive?

    judge_scale = JudgeScale.for(book)
    scale = judge_scale.values.presence || labels.keys.grep(Integer).sort
    segments = scale.map { |value| [ value, "#{judge_scale.label_for(value) || value}: #{value}", calculate_hsl_color(value, scale) ] }
    segments += NON_RATING_SEGMENTS

    segments.filter_map do |key, name, color|
      count = labels.fetch(key, 0)
      { name: name, count: count, percent: 100.0 * count / total, color: color } if count.positive?
    end
  end

  # Generate options for scorer dropdown with unique scale combinations
  # @param user [User] The user to get scorers for
  # @return [Array] [display_text, scorer_id, { data: { scale: '0,1' } }] for select options; the
  #   scale lets the AI judge form group scales by whether a judge's limit supports them
  def scorer_options_for_select user
    # Get unique scale combinations - only need one scorer per combination
    unique_options = []
    seen_combinations = Set.new

    user.scorers_involved_with.order(:id).pluck(:id, :scale, :scale_with_labels).each do |id, scale, scale_with_labels|
      combination_key = [ scale, scale_with_labels ]

      next if seen_combinations.include?(combination_key)

      display_text = format_scorer_scale_display(scale, scale_with_labels)
      unique_options << [ display_text, id, { data: { scale: Array(scale).join(',') } } ]
      seen_combinations.add(combination_key)
    end

    unique_options
  end

  # Find a scorer ID that matches the book's current scale and labels
  # @param user [User] The user to search scorers for
  # @param book [Book] The book to find matching scorer for
  # @return [Integer, nil] The scorer ID that matches, or nil if no match
  def matching_scorer_id_for_book user, book
    return nil if book&.scale.blank?

    # Use manual search because find_by doesn't work well with serialized columns
    matching_scorer = user.scorers_involved_with.order(:id).find do |scorer|
      scorer.scale == book.scale && scorer.scale_with_labels == book.scale_with_labels
    end

    matching_scorer&.id
  end

  # Format a scorer's scale and labels for display
  # @param scale [Array] The scale array (e.g., [0, 1, 2, 3])
  # @param scale_with_labels [Hash] The labels hash (e.g., {"0" => "Poor", "1" => "Fair"})
  # @return [String] Formatted display text
  def format_scorer_scale_display scale, scale_with_labels
    scale_display = scale.present? ? scale.join(',') : 'No scale'

    labels_preview = if scale_with_labels.present? && scale_with_labels.any?
                       first_two_labels = scale_with_labels.values.first(2).join(', ')
                       ellipsis = scale_with_labels.size > 2 ? '...' : ''
                       " (#{first_two_labels}#{ellipsis})"
                     else
                       ''
                     end

    "#{scale_display}#{labels_preview}"
  end

  # Header shared by a book's pages: the book's title (after an optional prefix
  # such as "Judgements for", and flagged when archived), the page's actions
  # from the block, then the book's tabs.
  def book_page_header(book, prefix: nil, &)
    title = safe_join([
      prefix,
      tag.i(class: 'bi bi-book'),
      book_title(book),
      (tag.span('Archived', class: 'badge bg-warning') if book.archived?)
    ].compact, ' ')
    safe_join([ page_header(title, &), render('books/tabs', book: book) ], "\n")
  end

  # True when the current page is part of the "Overview" tab family - the
  # Relevancy Engineer-facing pages nested as sub-tabs under Overview (as
  # opposed to Judge Overview and Calibration, which have no sub-tabs).
  def book_overview_family_active?
    # Scoped to books: other controllers have a show action too (a calibration's page).
    (make_active?({ controller: 'books' }) && make_active?({ action: 'show' })) ||
      make_active?({ action: 'judgement_stats' }) ||
      book_settings_active? ||
      make_active?({ action: 'export' }) ||
      make_active?({ controller: 'query_doc_pairs' }) ||
      make_active?({ controller: 'judgements' }) ||
      make_active?({ controller: 'import' })
  end

  # BooksController#edit backs both the "Share book" and "Settings" tabs.
  # Scoped to the books controller specifically because
  # Books::ImportController also has its own #edit action - action_name
  # alone can't tell those two apart.
  def book_settings_active?
    'books' == controller_name && 'edit' == action_name
  end

  # Returns AI judges that are available to add to this book
  # (AI judges the given user can access - owned directly, or shared via any
  # of their teams - that aren't already assigned to the book). Scoped to the
  # viewer, not book.owner: BooksController#edit/#update assign from the same
  # viewer-scoped set, so this must match or the banner can advertise a judge
  # the viewer isn't actually allowed to add.
  def available_ai_judges_for_book book, user
    AiJudge.for_owner(user).where.not(id: book.ai_judges.select(:id))
  end

  # Returns a hash mapping scorer_id to scale_length for use in JavaScript
  # @param user [User] The user to get scorers for
  # @return [Hash] Hash of scorer_id => scale_length
  def scorer_scale_lengths user
    result = {}
    user.scorers_involved_with.pluck(:id, :scale).each do |id, scale|
      scale_array = scale.is_a?(String) ? scale.split(',') : scale
      result[id] = scale_array&.length || 0
    end
    result
  end
end
