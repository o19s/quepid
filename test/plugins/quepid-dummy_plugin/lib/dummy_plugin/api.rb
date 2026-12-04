# frozen_string_literal: true

module DummyPlugin
  # A Rack app authenticated with a Quepid API key: the names of the key owner's cases.
  module Api
    def self.call env
      user = Quepid::Plugins.user_for(ActionDispatch::Request.new(env))
      return [ 401, { 'content-type' => 'application/json' }, [ '{"error":"unauthorized"}' ] ] unless user

      [ 200, { 'content-type' => 'application/json' }, [ { cases: Case.for_user(user).pluck(:case_name) }.to_json ] ]
    end
  end
end
