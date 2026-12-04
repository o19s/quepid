# frozen_string_literal: true

# An installation's Gemfile.plugins (Quepid's Gemfile plus its plugins, docs/plugins.md) wins.
plugins_gemfile = File.expand_path('../Gemfile.plugins', __dir__)
ENV['BUNDLE_GEMFILE'] ||= File.exist?(plugins_gemfile) ? plugins_gemfile : File.expand_path('../Gemfile', __dir__)

require 'bundler/setup' # Set up gems listed in the Gemfile.
require 'bootsnap/setup' # Speed up boot time by caching expensive operations.
