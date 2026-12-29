# frozen_string_literal: true

# Per-request (and per-job) state. Rails resets it at the start and end of every request and job.
class Current < ActiveSupport::CurrentAttributes
  attribute :app_setting
end
