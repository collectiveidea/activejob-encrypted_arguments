# frozen_string_literal: true

require_relative "lib/activejob/encrypted_arguments/version"

Gem::Specification.new do |spec|
  spec.name = "activejob-encrypted_arguments"
  spec.version = ActiveJob::EncryptedArguments::VERSION
  spec.authors = ["darronschall"]
  spec.email = ["darron.schall@gmail.com"]

  spec.summary = "Encrypts Active Job arguments where the queue stores them."
  spec.description = "Encrypts a job's last argument where the queue stores it, and decrypts it when the job runs. The arguments before it stay readable."
  spec.homepage = "https://github.com/darronschall/activejob-encrypted_arguments"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2.0"
  spec.metadata["allowed_push_host"] = "https://rubygems.org"
  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/darronschall/activejob-encrypted_arguments"
  spec.metadata["changelog_uri"] = "https://github.com/darronschall/activejob-encrypted_arguments/blob/main/CHANGELOG.md"

  # Uncomment the line below to require MFA for gem pushes.
  # This helps protect your gem from supply chain attacks by ensuring
  # no one can publish a new version without multi-factor authentication.
  # See: https://guides.rubygems.org/mfa-requirement-opt-in/
  # spec.metadata["rubygems_mfa_required"] = "true"

  # Specify which files should be added to the gem when it is released.
  # The `git ls-files -z` loads the files in the RubyGem that have been added into git.
  gemspec = File.basename(__FILE__)
  spec.files = IO.popen(%w[git ls-files -z], chdir: __dir__, err: IO::NULL) do |ls|
    ls.readlines("\x0", chomp: true).reject do |f|
      (f == gemspec) ||
        f.start_with?(*%w[bin/ Gemfile .gitignore .rspec spec/ .github/ .standard.yml])
    end
  end
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  # Uncomment to register a new dependency of your gem
  # spec.add_dependency "example-gem", ">= 1.0"

  # For more information and examples about making a new gem, check out our
  # guide at: https://guides.rubygems.org/make-your-own-gem/
end
