# frozen_string_literal: true

# Same rules as Api::V1::ScorersController#update: only the owner edits a scorer (an
# administrator also edits communal ones), and not when the install allows communal scorers only.
class UpdateScorerTool < ApplicationMCPTool
  description 'Change a scorer you own: its name or its code. Snapshots keep the scores they were run with; ' \
              'only new runs use the new code.'
  property :scorer_id, type: 'integer', required: true
  property :name, type: 'string'
  property :code, type: 'string', description: 'the JavaScript, in full (get_scorer gives the current code)'

  def perform
    raise Error, 'This Quepid allows communal scorers only' if Rails.application.config.communal_scorers_only

    scorer = find_scorer(scorer_id)
    raise Error, 'Cannot edit a scorer you do not own' unless scorer.owner == current_user || (scorer.communal && current_user.administrator?)

    scorer.update!({ name: name, code: code }.compact)
    track { Analytics::Tracker.track_scorer_updated_event current_user, scorer }
    respond scorer.as_json(only: [ :id, :name, :code, :scale, :communal, :owner_id, :updated_at ])
  end
end
