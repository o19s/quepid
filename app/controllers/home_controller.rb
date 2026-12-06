# frozen_string_literal: true

class HomeController < ApplicationController
  before_action :set_case, only: [ :case_prophet ]
  before_action :set_book_no_track, only: [ :book_summary_detail ]
  before_action :check_for_announcement, only: [ :show ]

  # @summary Returns a homepage.
  #
  # @parameter offset(query) [Integer]  Used for pagination of response data (default: 25 items per response). Specifies the offset of the next block of data to receive.
  # @parameter status(query) [Array<String>]   Filter by status. (e.g. status[]=inactive&status[]=deleted).
  # @parameter X-front(header) [String] Header for identify the front.
  def show
    flash.now[:notice] = params[:notice] if params[:notice].present?

    # with_counts adds a `case.queries_count` field, which avoids loading
    # all queries and makes bullet happy.
    @cases = @current_user.cases_involved_with.not_archived.with_counts
      .includes([ :metadata ])
      .order(Arel.sql('case_metadata.last_viewed_at IS NULL ASC, ' \
                      'case_metadata.last_viewed_at DESC, cases.id DESC'))
      .limit(10)

    LatestCaseScores.preload(@cases)

    @most_recent_cases = @cases[0...4].sort_by { |c| c.case_name.downcase }

    @most_recent_books = recent_books(4)

    # @lookup_for_books = {}
    # @most_recent_books.each do |book|
    #  judged_by_current_user = book.judgements.where(user: @current_user).count
    #  if judged_by_current_user.positive? && judged_by_current_user < book.query_doc_pairs.size
    #    @lookup_for_books[book] = book.query_doc_pairs.size - judged_by_current_user
    #  end
    # end

    @most_recent_books = @most_recent_books.sort_by { |b| b.name.downcase }

    # First login for the very first (automatically-promoted) administrator - see
    # User#promote_to_first_administrator?. Swaps the usual date/greeting header and
    # empty-state hero for a one-time, personalized welcome.
    @first_time_admin = @current_user.administrator? && @cases.empty? && @most_recent_books.empty?

    # Homepage is too slow so we have to cut some stuff out ;-(
    # candidate_cases = @cases.select { |kase| kase.scores.scored.count.positive? }
    # @grouped_cases = candidate_cases.group_by { |kase| kase.case_name.split(':').first }
    # @grouped_cases = @grouped_cases.select { |_key, value| value.count > 1 }
  end

  # rubocop:disable Metrics/AbcSize
  # rubocop:disable Metrics/MethodLength
  # rubocop:disable Metrics/CyclomaticComplexity
  # rubocop:disable Metrics/PerceivedComplexity
  def case_prophet
    # Check if the request is fresh based on the ETag
    if stale?(etag: @case, public: true)

      puts "we have decided we are stale for case #{@case.id} at #{@case.updated_at}"

      # Scoreless rows (runs where every query failed) have nothing to plot or fit; their
      # annotations still show through @annotation_data below.
      scores = @case.scores.where(scorer: @case.scorer).where.not(score: nil)

      unless scores.empty?
        @for_single_day = scores.first.updated_at.all_day.overlaps?(scores.last.updated_at.all_day)
        # When the latest run failed there is no current score to compare, so no trend
        # either: the card shows "No score" instead of a change since the last good run.
        @final = @case.scores.where(scorer: @case.scorer).last_one.score
      end

      data = scores.collect do |score|
        if @for_single_day
          { ds: score.updated_at.to_fs(:db), y: score.score, datetime: score.updated_at }
        else
          { ds: score.updated_at.to_date.to_fs(:db), y: score.score, datetime: score.updated_at.to_date }
        end
      end.uniq

      @annotation_data = @case.annotations.collect do |annotation|
        if @for_single_day
          { x: annotation.updated_at.to_fs(:db), message: annotation.message }
        else
          { x: annotation.updated_at.to_date.to_fs(:db), message: annotation.message }
        end
      end.uniq

      # warning! blunt filter below!
      data = data.uniq { |h| h[:ds] }
      data = data.map { |h| h.transform_keys(&:to_s) }

      do_changepoints = data.length >= 3 # need at least 3...
      if do_changepoints

        df = Rover::DataFrame.new(data)
        m = Prophet.new
        m.fit(df)

        last_changepoint = DateTime.parse(m.changepoints.last.to_s)
        initial = data.find { |h| h['datetime'].all_day.overlaps?(last_changepoint.all_day) }['y']
        # Guard the divide-by-zero: when the score at the changepoint is 0
        # (case had 0.0 then; common for new cases) the percentage delta is
        # mathematically undefined. Returning 0 means the template just hides
        # the arrow/badge entirely — better than "↓ NaN%".
        changepoint = initial.zero? || @final.nil? ? 0 : (100 * (@final - initial) / initial)

      end

      vega_data = data.map { |d| { x: d['ds'], y: d['y'] } }

      @prophet_case_data = {
        initial:          initial,
        final:            @final,
        changepoint:      changepoint.nil? ? 0 : changepoint,
        last_changepoint: last_changepoint,
        vega_data:        vega_data,
      }
      render layout: false
    end
  end
  # rubocop:enable Metrics/AbcSize
  # rubocop:enable Metrics/MethodLength
  # rubocop:enable Metrics/CyclomaticComplexity
  # rubocop:enable Metrics/PerceivedComplexity

  def book_summary_detail
    if stale?(etag: @book, public: true)

      puts "we have decided we are stale for book #{@book.id} at #{@book.updated_at}"
      render layout: false
    end
  end

  private

  def check_for_announcement
    return unless @current_user

    @announcement = Announcement.active.latest_unseen_for_user(@current_user).first
    AnnouncementViewed.create(user: @current_user, announcement: @announcement) if @announcement
  end
end
