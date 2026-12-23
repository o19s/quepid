# This file should contain all the record creation needed to seed the database with its default values.
# The data can then be loaded with the rails db:seed command (or created alongside the database with db:setup).
#
# Examples:
#
#   cities = City.create([{ name: 'Chicago' }, { name: 'Copenhagen' }])
#   Mayor.create(name: 'Emanuel', city: cities.first)

Scorer.where(name: 'nDCG@10').first_or_create!(
  scale:                  (0..3).to_a,
  scale_with_labels:      {"0":"Poor","1":"Fair","2":"Good","3":"Perfect"},
  show_scale_labels:      true,
  code:                   Rails.root.join('db/scorers/ndcg@10.js').read,
  name:                   'nDCG@10',
  communal:               true
)

Scorer.where(name: 'DCG@10').first_or_create(
  scale:              (0..3).to_a,
  scale_with_labels:  {"0":"Poor","1":"Fair","2":"Good","3":"Perfect"},
  show_scale_labels:  true,
  code:               Rails.root.join('db/scorers/dcg@10.js').read,
  name:               'DCG@10',
  communal:           true
)

Scorer.where(name: 'CG@10').first_or_create(
  scale:              (0..3).to_a,
  scale_with_labels:  {"0":"Poor","1":"Fair","2":"Good","3":"Perfect"},
  show_scale_labels:  true,
  code:               Rails.root.join('db/scorers/cg@10.js').read,
  name:               'CG@10',
  communal:           true
)

Scorer.where(name: 'P@10').first_or_create(
  scale:              (0..1).to_a,
  scale_with_labels:  {"0":"Irrelevant","1":"Relevant"},
  show_scale_labels:  true,
  code:               Rails.root.join('db/scorers/p@10.js').read,
  name:               'P@10',
  communal:           true
)

Scorer.where(name: 'AP@10').first_or_create(
  scale:              (0..1).to_a,
  scale_with_labels:  {"0":"Irrelevant","1":"Relevant"},
  show_scale_labels:  true,
  code:               Rails.root.join('db/scorers/ap@10.js').read,
  name:               'AP@10',
  communal:           true
)

Scorer.where(name: 'RR@10').first_or_create(
  scale:              (0..1).to_a,
  scale_with_labels:  {"0":"Irrelevant","1":"Relevant"},
  show_scale_labels:  true,
  code:               Rails.root.join('db/scorers/rr@10.js').read,
  name:               'RR@10',
  communal:           true
)

Scorer.where(name: 'ERR@10').first_or_create(
  scale:              (0..3).to_a,
  scale_with_labels:  {"0":"Poor","1":"Fair","2":"Good","3":"Perfect"},
  show_scale_labels:  true,
  code:               Rails.root.join('db/scorers/err@10.js').read,
  name:               'ERR@10',
  communal:           true
)

Scorer.where(name: 'XDCG@10', communal: true).first_or_create(
  scale:              (0..3).to_a,
  scale_with_labels:  {"0":"Poor","1":"Fair","2":"Good","3":"Perfect"},
  show_scale_labels:  true,
  code:               Rails.root.join('db/scorers/xdcg@10.js').read,
  name:               'XDCG@10',
  communal:           true
)

# SelectionStrategy removed - now hardcoded to Multiple Raters strategy
