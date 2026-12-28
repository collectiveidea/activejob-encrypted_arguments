# frozen_string_literal: true

require "activejob/encrypted_arguments"

# The first version whose dashboard shows a job's arguments through `display_arguments`.
gem "good_job", "~> 4.23"
require "good_job"

require_relative "good_job/display"
require_relative "good_job/reencryption"

module ActiveJob
  module EncryptedArguments
    # What the gem does for an app whose queue is GoodJob, loaded with
    # `require "activejob/encrypted_arguments/good_job"`: {Display}, for its
    # dashboard, and {Reencryption}, for its stored jobs.
    #
    # It isn't named `GoodJob`, since a job that includes {EncryptedArguments}
    # finds the module's constants before the top level's, and would take it for
    # GoodJob itself.
    module GoodJobExtension
      # Adds the rake task `encrypted_arguments:good_job:reencrypt`.
      class Railtie < ::Rails::Railtie
        rake_tasks { load File.expand_path("good_job/tasks.rake", __dir__) }
      end

      ActiveSupport.on_load(:good_job_job) { prepend Display }
      ActiveSupport.on_load(:good_job_execution) { prepend Display }
    end
  end
end
