# frozen_string_literal: true

# An AI judge is a User (STI) that produces judgements automatically via an
# LLM instead of logging in and rating documents by hand.
# == Schema Information
#
# Table name: users
#
#  id                          :integer          not null, primary key
#  administrator               :boolean          default(FALSE)
#  agreed                      :boolean
#  agreed_time                 :datetime
#  company                     :string(255)
#  completed_case_wizard       :boolean          default(FALSE), not null
#  email                       :string(80)
#  email_marketing             :boolean          default(FALSE), not null
#  invitation_accepted_at      :datetime
#  invitation_created_at       :datetime
#  invitation_limit            :integer
#  invitation_sent_at          :datetime
#  invitation_token            :string(255)
#  invitations_count           :integer          default(0)
#  locked                      :boolean
#  locked_at                   :datetime
#  name                        :string(255)
#  num_logins                  :integer
#  options                     :json
#  password                    :string(120)
#  profile_pic                 :string(4000)
#  reset_password_sent_at      :datetime
#  reset_password_token        :string(255)
#  stored_raw_invitation_token :string(255)
#  system_prompt               :string(4000)
#  type                        :string(255)
#  created_at                  :datetime         not null
#  updated_at                  :datetime         not null
#  connection_id               :bigint
#  default_scorer_id           :integer
#  escalates_to_id             :integer
#  invited_by_id               :integer
#  owner_id                    :integer
#
# Indexes
#
#  index_users_on_connection_id         (connection_id)
#  index_users_on_default_scorer_id     (default_scorer_id)
#  index_users_on_escalates_to_id       (escalates_to_id)
#  index_users_on_invitation_token      (invitation_token) UNIQUE
#  index_users_on_invited_by_id         (invited_by_id)
#  index_users_on_name                  (name)
#  index_users_on_reset_password_token  (reset_password_token) UNIQUE
#  index_users_on_type                  (type)
#  index_users_owner_id                 (owner_id)
#  ix_user_username                     (email) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (default_scorer_id => scorers.id)
#  fk_rails_...  (escalates_to_id => users.id) ON DELETE => nullify
#  fk_rails_...  (invited_by_id => users.id)
#
class AiJudge < User
  belongs_to :owner, class_name: 'User', optional: true

  # Where to reach the provider and the key to use (ADR 0005). A judge without one doesn't run
  # (judging_problem). The app won't delete a connection judges use, but one destroyed outside it
  # nullifies its judges', and MigrateAiJudgesToConnections skipped judges that had neither a key
  # nor a URL. Saving a judge
  # requires one (AiJudgesController), so code that builds judges directly needn't.
  belongs_to :connection, optional: true, inverse_of: :ai_judges

  # The judge this one wakes when it is unsure of an answer. A judge that
  # another judge points at is on call: it sleeps until escalated to
  # (docs/todo/escalating_judges.md).
  belongs_to :escalates_to,
             class_name: 'AiJudge',
             optional:   true,
             inverse_of: :escalated_from
  has_many :escalated_from,
           class_name:  'AiJudge',
           foreign_key: :escalates_to_id,
           inverse_of:  :escalates_to,
           dependent:   :nullify

  # Only AiJudge (not User generally) has an owner to scope by - keep the
  # concern here rather than on User, where for_user(user) would build SQL
  # against a nonexistent users.owner column.
  include ForUserScope

  validates :name, presence: true
  validates :system_prompt, length: { maximum: 4000 }, allow_nil: true, presence: true
  validate :escalation_chain_does_not_loop, if: :escalates_to_id_changed?
  validate :supported_scales_are_well_formed
  validate :image_settings_fit_provider
  include ConnectionConsumer

  before_validation :leave_own_settings_for_connection

  def on_call?
    escalated_from.any?
  end

  # "Judge A and Judge B", for the "woken by"/"on call for" messaging shown
  # wherever this judge's on-call status is displayed.
  def escalated_from_names
    escalated_from.map(&:name).sort.to_sentence
  end

  # { judge id => name of the judge it wakes } for those of `ids` that wake
  # somebody, in two queries -- for pages that list many judges.
  def self.escalation_target_names ids
    links = where(id: ids).where.not(escalates_to_id: nil).pluck(:id, :escalates_to_id)
    names = where(id: links.map(&:last)).pluck(:id, :name).to_h
    links.to_h { |id, target_id| [ id, names[target_id] ] }
  end

  # The provider the judge speaks. Judges saved before providers were a concept are OpenAI-shaped.
  def llm_provider_key
    LlmProvider.find(judge_options[:llm_provider])&.key || 'openai'
  end

  # Runs this judge's calls through its connection; see connected? first.
  def llm_service
    LlmService.new(connection, judge_options)
  end

  # Whether this judge can call its provider at all. Reads the id, so a list of judges
  # (Judge Activity rows) doesn't load every connection to ask.
  def connected?
    connection_id.present?
  end

  def judge_options
    opts = options&.dig('judge_options') || {}
    opts.deep_symbolize_keys
  end

  def judge_options= value
    self.options = (options || {}).merge('judge_options' => value.to_h.deep_stringify_keys)
  end

  # The scales this judge can rate on, e.g. [[0, 1, 2, 3]] for a classifier
  # trained on four labels; [] means any scale. Kept in judge_options as the
  # text typed into the form, one scale per line ("0,1,2,3\n0,1").
  def supported_scales
    parse_supported_scales
  rescue ArgumentError
    []
  end

  # The limits as people read them, e.g. "0,1,2,3 or 0,1".
  def supported_scales_label
    supported_scales.map { |scale| scale.join(',') }.join(' or ')
  end

  # Exact match only: a model that predicts 0..3 can't fill a 0/1 or 0..4 book.
  def supports_scale? values
    supported = supported_scales
    supported.empty? || supported.include?(Array(values).map(&:to_i).sort)
  end

  # Why this judge can't judge a book on these scale values, or nil. Every place that runs a judge,
  # queues one, wakes one or offers its run button asks this, so they refuse for the same reasons.
  def judging_problem scale_values
    return 'it has no connection (choose one on its page)' unless connected?

    "it can't rate this book's scale (#{Array(scale_values).join(',')})" unless supports_scale?(scale_values)
  end

  # The judge_options a judge would end up with once connected: the provider becomes the
  # connection's. Shared by leave_own_settings_for_connection (actually saving) and the wizard's
  # draft_judge (previewing a connection switch before anyone saves).
  def self.judge_options_with_connection_provider judge_options, connection
    return judge_options unless connection && LlmProvider.find(connection.provider)

    judge_options.merge(llm_provider: connection.provider)
  end

  # Why connection can't run an AI judge, or nil - the capability half of connection_problem,
  # pulled out so the wizard's draft_judge preview can check it too without saving (its unsaved
  # AiJudge never runs before_validation/connection_problem).
  def self.unsupported_for_judging_reason connection
    definition = connection.provider_definition
    label = definition&.label || connection.provider
    "to #{label} can't run an AI judge" unless definition&.capabilities&.intersect?(%w[chat typed_judge])
  end

  private

  # Why the connection doesn't fit this judge, or nil. The first thing wrong is the one worth saying.
  def connection_problem
    capability_problem = self.class.unsupported_for_judging_reason(connection)
    return capability_problem if capability_problem

    "isn't one you can use" unless connection_usable_by_owner?
  end

  # On a connection, the provider is the connection's. A URL and timeout of the judge's own (left
  # in judge_options by MigrateAiJudgesToConnections) are never read, so they're cleared on save.
  def leave_own_settings_for_connection
    return unless connection

    self.judge_options = self.class
      .judge_options_with_connection_provider(judge_options, connection)
      .except(:llm_service_url, :llm_timeout)
  end

  # supported_scales swallows a bad line as "any scale" so a judge keeps
  # running; saving one has to say so instead.
  def supported_scales_are_well_formed
    parse_supported_scales
  rescue ArgumentError
    errors.add(:supported_scales, 'must be whole numbers separated by commas, one scale per line (e.g. 0,1,2,3)')
  end

  # The image type and resize size come from what the provider accepts, declared in LlmProvider
  # (ADR 0009 D10, D11). Refused rather than clamped or swapped, so nothing is saved that the
  # person didn't type. Runs after leave_own_settings_for_connection, so a connection switch is
  # checked against the new provider.
  def image_settings_fit_provider
    provider = LlmProvider.find(llm_provider_key)
    image_type = judge_options[:llm_image_type].presence
    errors.add(:image_type, "#{image_type} isn't available for #{provider.label}") if image_type && provider.allowed_image_types.exclude?(image_type)
    image_timeout_fits(provider, image_type || provider.default_image_type)

    dimensions = judge_options[:llm_image_dimensions]
    return if dimensions.blank?

    bounds = provider.supports_images? && provider.image_dimensions
    return errors.add(:image_dimensions, "can't be set for #{provider.label}") unless bounds
    return errors.add(:image_dimensions, 'only apply to base64 images, not URLs') if 'url' == (image_type || provider.default_image_type)

    pixels = Integer(dimensions.to_s, 10, exception: false)
    return if pixels&.between?(bounds[:min], bounds[:max])

    errors.add(:image_dimensions, "must be a whole number between #{bounds[:min]} and #{bounds[:max]} px for #{provider.label}")
  end

  # Only a base64 image is downloaded by Quepid, so only then is there a download to time out.
  def image_timeout_fits provider, image_type
    timeout = judge_options[:llm_image_timeout]
    return if timeout.blank?
    return errors.add(:image_timeout, "can't be set for #{provider.label}") unless provider.allowed_image_types.include?('base64')
    return errors.add(:image_timeout, 'only applies to base64 images, not URLs') unless 'base64' == image_type

    range = DocumentImage::TIMEOUT_RANGE
    seconds = Float(timeout.to_s, exception: false)
    errors.add(:image_timeout, "must be a number of seconds between #{range.min} and #{range.max}") unless range.cover?(seconds)
  end

  # Raises ArgumentError on anything that isn't whole numbers; callers decide
  # whether that means "any scale" or a validation error.
  def parse_supported_scales
    judge_options[:supported_scales].to_s.lines.filter_map do |line|
      values = line.split(',').map(&:strip).compact_blank
      values.map { |v| Integer(v, 10) }.uniq.sort if values.any?
    end
  end

  # A loop would leave every judge in it on call, so nobody in it would ever
  # judge. Walks the chain from the new target; it is short, so one query per
  # step is fine.
  def escalation_chain_does_not_loop
    if escalates_to_id.present? && escalates_to_id == id
      errors.add(:escalates_to, 'cannot be this judge itself')
      return
    end

    seen = Set.new
    current = escalates_to
    while current
      if current.id == id || !seen.add?(current.id)
        errors.add(:escalates_to, 'would wake a judge that already escalates back to this one')
        return
      end
      current = current.escalates_to
    end
  end
end
