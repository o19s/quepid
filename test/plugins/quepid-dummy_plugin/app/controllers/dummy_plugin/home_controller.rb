# frozen_string_literal: true

module DummyPlugin
  class HomeController < ::ApplicationController
    def index
      @case_names = current_user.cases_involved_with.pluck(:case_name)
    end
  end
end
