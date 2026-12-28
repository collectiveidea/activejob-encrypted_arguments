# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"

RSpec::Core::RakeTask.new(:spec) { ENV["COVERAGE"] = "true" }

require "standard/rake"

task default: %i[spec standard]
