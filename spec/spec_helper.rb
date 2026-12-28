# frozen_string_literal: true

if ENV["COVERAGE"]
  require "simplecov"

  SimpleCov.start do
    cover "lib/**/*.{rb,rake}"
    # The gemspec loads version.rb, so Bundler runs it before SimpleCov can start.
    skip "lib/activejob/encrypted_arguments/version.rb"
    coverage :line, minimum: 100
    coverage :branch, minimum: 100
  end
end

require "activejob/encrypted_arguments"

RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = ".rspec_status"

  # Disable RSpec exposing methods globally on `Module` and `main`
  config.disable_monkey_patching!

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end
end
