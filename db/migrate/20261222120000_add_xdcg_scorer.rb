# frozen_string_literal: true

class AddXdcgScorer < ActiveRecord::Migration[8.1]
  # No down: cases may already be using the scorer.
  def up
    Scorer.where(name: 'XDCG@10', communal: true).first_or_create!(
      scale:             (0..3).to_a,
      scale_with_labels: { '0': 'Poor', '1': 'Fair', '2': 'Good', '3': 'Perfect' },
      show_scale_labels: true,
      code:              Rails.root.join('db/scorers/xdcg@10.js').read
    )
  end
end
