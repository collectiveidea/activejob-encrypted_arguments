# frozen_string_literal: true

require "action_controller/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "activejob/encrypted_arguments/good_job"
require "erb"

ENV["RAILS_ENV"] = "test"
# Rails would take it over database.yml, and a run drops the database it is given.
ENV.delete("DATABASE_URL")

# A Rails app with GoodJob's dashboard, on a database it makes afresh. Postgres'
# own variables, such as PGHOST, say which server that is on.
class GoodJobApp < Rails::Application
  config.load_defaults Rails::VERSION::STRING.to_f
  config.root = File.expand_path("good_job_app", __dir__)
  config.eager_load = false
  config.consider_all_requests_local = true
  config.logger = Logger.new(nil)
  config.secret_key_base = "secret"
  config.hosts.clear
  config.action_controller.allow_forgery_protection = false
  config.active_job.queue_adapter = :good_job
  config.good_job.execution_mode = :external
  config.good_job.dequeue_query_sort = :scheduled_at

  # Creates the database, and GoodJob's tables with the migration its installer writes.
  def self.create_database
    ActiveRecord::Tasks::DatabaseTasks.purge(ActiveRecord::Base.connection_db_config)

    migration_version = "[#{ActiveRecord::Migration.current_version}]"
    template = File.join(Gem.loaded_specs.fetch("good_job").full_gem_path, "lib/generators/good_job/templates/install/migrations/create_good_jobs.rb.erb")
    eval(ERB.new(File.read(template)).result(binding)) # rubocop:disable Security/Eval
    ActiveRecord::Migration.suppress_messages { CreateGoodJobs.migrate(:up) }
  end
end

GoodJobApp.initialize!
GoodJobApp.routes.draw { mount GoodJob::Engine => "/good_job" }
GoodJobApp.create_database
