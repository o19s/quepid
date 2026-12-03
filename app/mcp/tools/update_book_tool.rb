# frozen_string_literal: true

class UpdateBookTool < ApplicationMCPTool
  description "Change a book's name, guidelines, flags or judgement merging. A new merge rule or tiers " \
              "re-syncs the ratings of the book's cases."
  property :book_id, type: 'integer', required: true
  property :name, type: 'string'
  property :scoring_guidelines, type: 'string'
  property :support_implicit_judgements, type: 'boolean'
  property :show_rank, type: 'boolean'
  property :archived, type: 'boolean'
  property :rank_depth, type: 'integer', description: 'judge only pairs ranked this high or better; 0 clears'
  property :judgement_merge_rule, type:        'string',
                                  description: "how a pair's judgements combine: #{Book.judgement_merge_rules.keys.join(', ')}"
  property :judgement_merge_tiers, type:        'string',
                                   description: "judge kinds in priority order, comma-separated (e.g. 'human,ai'; " \
                                                "kinds: #{Judgement::JUDGE_KINDS.join(', ')}): only the first kind a pair " \
                                                "has counts; '' clears"

  def perform
    book = find_book(book_id)
    attributes = { name: name, scoring_guidelines: scoring_guidelines,
                   support_implicit_judgements: support_implicit_judgements, show_rank: show_rank,
                   archived: archived, judgement_merge_rule: judgement_merge_rule }.compact
    attributes[:rank_depth] = rank_depth.positive? ? rank_depth : nil unless rank_depth.nil?
    attributes[:judgement_merge_tier_list] = judgement_merge_tiers unless judgement_merge_tiers.nil?
    book.update!(attributes)
    respond book_json(book).merge(book.as_json(only: [ :rank_depth, :judgement_merge_rule, :judgement_merge_tiers ]))
  end
end
