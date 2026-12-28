# ActiveJob::EncryptedArguments

[![Gem version](https://img.shields.io/gem/v/activejob-encrypted_arguments)](https://rubygems.org/gems/activejob-encrypted_arguments)
[![100% coverage](https://img.shields.io/github/actions/workflow/status/collectiveidea/activejob-encrypted_arguments/main.yml?branch=main&label=100%25%20coverage)](https://github.com/collectiveidea/activejob-encrypted_arguments/actions/workflows/main.yml?query=branch%3Amain)
[![Ruby code style: Standard](https://img.shields.io/badge/code_style-standard-brightgreen.svg)](https://github.com/standardrb/standard)

This gem encrypts the last argument of an Active Job job where the queue stores it, and decrypts it when the job runs. The arguments before it stay readable, so you can still search for a job in the queue.

Use it when a job must carry a secret, such as a password reset token, and you don't want the secret to sit in plain text in your database, its backups, or the queue's dashboard.

## Requirements

- Ruby 3.3 or later
- Active Job 7.2, 8.0, or 8.1

Rails 8.0 does not work with version 3 of the `json` gem. If your app uses Rails 8.0, add `gem "json", "< 3"` to its Gemfile.

## Installation

Add the gem to your app:

```bash
bundle add activejob-encrypted_arguments
```

## Usage

### Set the encryptor

Give the gem a key of 32 bytes. Make one with `ruby -rsecurerandom -e 'puts SecureRandom.hex(32)'`, and store it with your app's other secrets. Then set the encryptor in an initializer:

```ruby
# config/initializers/encrypted_job_arguments.rb
ActiveJob::EncryptedArguments.encryptor = ActiveJob::EncryptedArguments.encryptor_for(
  [ENV.fetch("JOB_ENCRYPTION_KEY")].pack("H*")
)
```

A job that uses the module raises an error if the encryptor is not set. The test adapter does not use the encryptor, so your tests may not show that the setting is missing.

`ENV.fetch` stops the app at boot when the key is missing. If you build assets without the app's secrets, skip the initializer there: `return if ENV["SECRET_KEY_BASE_DUMMY"]`.

### Encrypt a job's last argument

Include the module in the job, and put the secrets in the last argument. Keyword arguments count as one last argument.

```ruby
class SendResetLinkJob < ApplicationJob
  include ActiveJob::EncryptedArguments

  self.log_arguments = false

  def perform(user_id, token:)
    # ...
  end
end
```

Set `log_arguments` to `false`, because Active Job logs the arguments after it decrypts them.

The queue stores the arguments in this form:

```json
[42, {"_encrypted": "..."}]
```

Jobs that were in the queue before you included the module still run. The reverse is not true: a process without the module passes the encrypted form to `perform`. So take care when you add or remove it:

- **To add it**, deploy it to the workers before the processes that queue jobs.
- **To remove it**, or to roll back past it, first let the queue run out of encrypted jobs.

### Pass more than one secret

Pass each secret as a keyword argument. Active Job stores all the keywords as one hash, so the gem encrypts them together:

```ruby
def perform(user_id, token:, pin:)
```

```ruby
SendResetLinkJob.perform_later(user.id, token: token, pin: pin)
```

A hash or an array as the last argument works too. Do not pass the secrets as separate positional arguments. In `perform(user_id, token, pin)`, the gem encrypts only `pin`, and the queue stores `token` in plain text.

An argument that you want to search for in the queue must be positional and come before the secrets. The gem encrypts every keyword, even one that is not a secret.

### Rotate the key

Let the initializer read every key from the environment. Then each step of a rotation changes only the environment:

```ruby
# config/initializers/encrypted_job_arguments.rb
key = ->(hex) { [hex].pack("H*") }

ActiveJob::EncryptedArguments.encryptor = ActiveJob::EncryptedArguments.encryptor_for(
  key.(ENV.fetch("JOB_ENCRYPTION_KEY")),
  previous: ENV.fetch("JOB_ENCRYPTION_PREVIOUS_KEYS", "").split(",").map(&key),
  transitional: ENV.key?("JOB_ENCRYPTION_TRANSITIONAL")
)
```

Outside a rotation, set only `JOB_ENCRYPTION_KEY`.

To rotate, use two deploys. While a deploy runs, old and new processes work side by side, and each one must be able to read what the other stores. So the first deploy is `transitional`, as in [Rails' own rotations](https://api.rubyonrails.org/classes/ActiveSupport/MessageEncryptors.html): every process can read with the new key, but the first of the previous keys still encrypts.

1. Make a new key. Put it in `JOB_ENCRYPTION_KEY`, and move the old one to the front of `JOB_ENCRYPTION_PREVIOUS_KEYS`. Set `JOB_ENCRYPTION_TRANSITIONAL` to `true`, and deploy.
2. When every process runs the first deploy, remove `JOB_ENCRYPTION_TRANSITIONAL`, and deploy again. Do not set it to `false`, because the initializer checks only that it is there. New jobs now use the new key, and jobs under the old key still run.
3. When every process runs the second deploy, wait until no stored job uses the old key, or move the stored jobs to the new key, as the next section shows. A check made before then does not count, because a process on the first deploy can still queue a job under the old key.
4. Remove the old key from `JOB_ENCRYPTION_PREVIOUS_KEYS`, and deploy.

### Move stored jobs to the new key

If your queue is GoodJob, the gem has [a task for this](#use-the-gem-with-goodjob). For another queue, write your own with `reencrypt`.

`ActiveJob::EncryptedArguments.reencrypt(arguments)` takes the array of arguments from a stored job. It returns the array under the current key, or `nil` when nothing has to change. Your code reads and writes the rows, because each queue stores its jobs in a different way.

A `nil` means only that this job does not need the old key. It does not mean that you can remove the key. For that, every stored job must return `nil` after every process runs the second deploy.

During the first deploy, `reencrypt` raises an error, because the old key still encrypts.

Pass only the array. Some queues give you the whole serialized job, and the array is under its `"arguments"` key. In Solid Queue, for example, that is `job.arguments["arguments"]`. `reencrypt` raises an `ArgumentError` for anything but an array.

### Use the gem with GoodJob

The gem has an optional part for [GoodJob](https://github.com/bensheldon/good_job) 4, from version 4.23. Load it in your Gemfile:

```ruby
gem "activejob-encrypted_arguments", require: "activejob/encrypted_arguments/good_job"
```

It does two things:

- GoodJob's dashboard shows an encrypted argument as `[ENCRYPTED]`. A job with `log_arguments` set to `false` still shows each argument as `[FILTERED]`.
- The rake task `encrypted_arguments:good_job:reencrypt` moves the stored jobs, and the record of each execution, to the current key.

Run the task in step 3 of a key rotation, when every process runs the second deploy:

```bash
bin/rails encrypted_arguments:good_job:reencrypt
```

Run it again until it says that nothing needs a previous key. Then you can remove the old key.

The task raises an error during the first deploy, because the old key still encrypts. If no key decrypts a queued job, the task exits with status 1 and says how many there are. Add their key as a previous key, deploy, and run the task again. If you no longer have the key, discard those jobs. To run the same code without the task, call `ActiveJob::EncryptedArguments::GoodJobExtension::Reencryption.call`, which returns the counts.

### Jobs that no key can read

If no key decrypts an argument, the job raises `ActiveJob::DeserializationError`. It does the same when the decrypted message does not have the form that the gem writes. If your `ApplicationJob` has `discard_on ActiveJob::DeserializationError`, a job whose key is missing is discarded, and its work is lost.

### Test that a job encrypts its secrets

A job's specs do not show whether it encrypts anything, because the arguments stay in plain text on Active Job's test adapter. For RSpec, the gem has a matcher that checks this. Load it in `spec/rails_helper.rb`:

```ruby
require "activejob/encrypted_arguments/rspec"
```

Then name the arguments of `perform` that hold secrets:

```ruby
RSpec.describe SendResetLinkJob do
  it { expect(described_class).to encrypt_arguments(:token) }
end
```

The matcher reads the signature of `perform`, and does not run the job. It fails in these cases:

- The job does not include the module.
- `perform` has no argument of that name. If `perform` collects its keywords in `**secrets`, name `:secrets`.
- The queue can store the argument in plain text, because another argument can come after it. For example, `perform(user_id, token, force: false)` does not encrypt `token` in a call that passes `force`. A splat such as `*tokens` fails too, because the gem encrypts only the last of its values.

It does not check `log_arguments`. For that, add `it { expect(described_class.log_arguments).to be false }`.

## Limits

- The gem encrypts only the last argument. Do not put a secret in an earlier one.
- The gem protects against a person who can read the queue, not one who can write to it. A job accepts a last argument in plain text, and an encrypted argument is not tied to its job, so a person with write access can forge arguments or copy them to another job.
- Code that subscribes to Active Job's notifications receives the job with its arguments decrypted, even with `log_arguments` set to `false`. This includes error trackers and performance monitors. Check what yours record.
- The gem does not encrypt error messages. If a job raises an error that contains the secret, the queue can store it.
- On Active Job's test adapter, the arguments stay in plain text so that test helpers and matchers can read them.
- The gem overrides three private methods of Active Job. Each version of the gem allows only the Rails versions that it was tested with.

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `rake spec` to run the tests. The tests for GoodJob need a Postgres server. They drop and create a database named `activejob_encrypted_arguments_test` on it, and Postgres' own environment variables, such as `PGHOST`, say where the server is. To test against one version of Rails, name its Gemfile: `BUNDLE_GEMFILE=gemfiles/rails_7.2.gemfile bundle exec rake spec`. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

`rake spec` fails if the tests do not run every line and every branch in `lib`. Its report is in `coverage/index.html`. To run only some of the tests, use `bundle exec rspec` with a path. It does not check the coverage.

To release a new version:

1. Change the version in `lib/activejob/encrypted_arguments/version.rb`, and run `bundle install`.
2. Give the changes in `CHANGELOG.md` a heading with the version and the date.
3. Merge the change into `main`, and push a tag of the version, such as `v0.2.0`.

GitHub Actions then runs the tests, publishes the gem to [RubyGems.org](https://rubygems.org), and creates the GitHub release.

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/collectiveidea/activejob-encrypted_arguments.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
