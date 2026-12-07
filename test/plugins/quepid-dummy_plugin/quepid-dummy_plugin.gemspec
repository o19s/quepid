# frozen_string_literal: true

# A minimal Quepid plugin, loaded only by the test suite (Gemfile :test group), to test the
# plugin contract: registration, mounting, the Quepid layout and API-key auth. docs/plugins.md
Gem::Specification.new do |s|
  s.name     = 'quepid-dummy_plugin'
  s.version  = '0.1.0'
  s.summary  = 'Quepid test plugin'
  s.authors  = [ 'Quepid' ]
  s.license  = 'Apache-2.0'
  s.files    = Dir['lib/**/*', 'app/**/*', 'config/**/*', 'mappers/**/*', 'public/**/*']
  s.required_ruby_version = '>= 4.0'
  s.metadata['rubygems_mfa_required'] = 'true'
end
