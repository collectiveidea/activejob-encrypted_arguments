# frozen_string_literal: true

require_relative "lib/activejob/encrypted_arguments/version"

Gem::Specification.new do |spec|
  spec.name = "activejob-encrypted_arguments"
  spec.version = ActiveJob::EncryptedArguments::VERSION
  spec.authors = ["Collective Idea"]
  spec.email = ["info@collectiveidea.com"]

  spec.summary = "Encrypts Active Job arguments where the queue stores them."
  spec.description = "Encrypts a job's last argument where the queue stores it, and decrypts it when the job runs. The arguments before it stay readable."
  spec.homepage = "https://github.com/collectiveidea/activejob-encrypted_arguments"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3.0"
  spec.metadata["allowed_push_host"] = "https://rubygems.org"
  spec.metadata["source_code_uri"] = "https://github.com/collectiveidea/activejob-encrypted_arguments"
  spec.metadata["changelog_uri"] = "https://github.com/collectiveidea/activejob-encrypted_arguments/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  # Specify which files should be added to the gem when it is released.
  # The `git ls-files -z` loads the files in the RubyGem that have been added into git.
  gemspec = File.basename(__FILE__)
  spec.files = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true).reject do |f|
      (f == gemspec) ||
        f.start_with?(*%w[bin/ Gemfile .gitignore .rspec spec/ gemfiles/ .github/ .standard.yml])
    end
  end
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  # Capped at the last tested minor version: the gem overrides private methods
  # of Active Job, and a release that moves them would store secrets in the clear.
  spec.add_dependency "activejob", ">= 7.2", "< 8.2"
end
