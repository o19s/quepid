# frozen_string_literal: true

class CasesController < ApplicationController
  include Pagy::Method

  before_action :set_case, only: [ :archive, :unarchive, :destroy, :destroy_queries ]

  # The case list's owner filter values; anything else lists every involved case.
  OWNER_FILTERS = %w[mine shared].freeze

  def index
    @archived = deserialize_bool_param(params[:archived])
    @filter_q = params[:q].to_s.strip
    @filter_team_id = params[:team_id].to_s.strip
    @filter_owner = params[:owner].to_s.presence_in(OWNER_FILTERS)

    # Get all cases the user is involved with (owned or via teams)
    query = filter_by_owner(current_user.cases_involved_with)

    # Apply team filter
    query = query.joins(:teams).where(teams: { id: @filter_team_id }) if @filter_team_id.present?

    # Apply search filter
    query = query.search_by(@filter_q, :case_name).or(query.where(id: @filter_q.to_i)) if @filter_q.present?

    # Apply archived filter
    query = query.where(archived: @archived)

    # Collapse any duplicates the team join produced by matching on ids, then
    # build the query we actually render from a clean scope. Selecting DISTINCT
    # over every column would ask the database to compare whole `cases` rows,
    # including a json options column.
    query = Case.where(id: query.reselect(:id).distinct)

    # Include associations and counts for efficient loading
    query = query.with_counts
    # query = query.includes([ :metadata ])
    # query = query.order('`case_metadata`.`last_viewed_at` DESC, `cases`.`id` DESC')
    query = query.includes(:owner, :teams)

    # Paginate results
    @pagy, @cases = pagy(query)
    @last_scores = Score.latest_summaries_for_cases(@cases.map(&:id)).index_by(&:case_id)
    @ratings_counts = Case.ratings_count_by_case_id(@cases.map(&:id))
  end

  # Archive a case (mark archived and set current_user as owner)
  def archive
    @case.owner = current_user
    @case.mark_archived!
    Analytics::Tracker.track_case_archived_event(current_user, @case)
    flash[:notice] = "Case #{@case.case_name} archived."

    redirect_after_action cases_path
  end

  # Unarchive a case
  def unarchive
    @case.archived = false
    @case.save
    flash[:notice] = "Case #{@case.case_name} unarchived."

    redirect_to cases_path, status: :see_other
  end

  # Permanently delete a case
  def destroy
    case_name = @case.case_name
    @case.really_destroy
    Analytics::Tracker.track_case_deleted_event(current_user, @case)
    flash[:notice] = "Case #{case_name} deleted."

    redirect_after_action cases_path
  end

  # Delete all queries (and their ratings) for a case
  def destroy_queries
    @case.queries.destroy_all
    flash[:notice] = "All queries deleted for case #{@case.case_name}."

    redirect_after_action case_core_path(id: @case.id, try_number: @case.last_try_number)
  end

  private

  # "shared" is every involved case the user doesn't own, including team cases whose owner is gone.
  def filter_by_owner query
    case @filter_owner
    when 'mine' then query.where(owner: current_user)
    when 'shared' then query.where.not(owner: current_user).or(query.where(owner: nil))
    else query
    end
  end

  def require_login
    return super unless request.format.json? && %w[archive destroy destroy_queries].include?(action_name)
    return if current_user

    render json: { redirect_url: new_session_path }, status: :unauthorized
  end

  def redirect_after_action path
    respond_to do |format|
      format.html { redirect_to path, status: :see_other }
      format.json { render json: { redirect_url: path } }
    end
  end

  def set_case
    @case = current_user.cases_involved_with.find_by(id: params[:id])

    return if @case

    respond_to do |format|
      format.html do
        flash[:alert] = 'Case not found.'
        redirect_to cases_path, status: :see_other
      end
      format.json { render json: { error: 'Case not found.' }, status: :not_found }
    end
  end
end
