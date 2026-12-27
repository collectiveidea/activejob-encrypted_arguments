# ActiveJob::EncryptedArguments

This gem encrypts the last argument of an Active Job job where the queue stores it, and decrypts it when the job runs. The arguments before it stay readable, so you can still search for a job in the queue.

Use it when a job must carry a secret, such as a password reset token, and you don't want the secret to sit in plain text in your database, its backups, or the queue's dashboard.

## Requirements

- Ruby 3.3 or later
- Active Job 7.2, 8.0, or 8.1

Rails 8.0 does not work with version 3 of the `json` gem. If your app uses Rails 8.0, add `gem "json", "< 3"` to its Gemfile.

## Installation

The gem is not on RubyGems.org yet. Add it to your Gemfile from GitHub:

```ruby
gem "activejob-encrypted_arguments", github: "darronschall/activejob-encrypted_arguments"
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

A job that uses the module raises an error if the encryptor is not set.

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

Jobs that were in the queue before you included the module still run.

### Rotate the key

1. Make a new key. Pass it as the current key, and pass the old key in `previous`:

   ```ruby
   ActiveJob::EncryptedArguments.encryptor = ActiveJob::EncryptedArguments.encryptor_for(new_key, previous: [old_key])
   ```

2. Deploy the change to every process that queues or runs jobs. New jobs use the new key, and jobs under the old key still run.
3. Wait until no stored job uses the old key, or move the stored jobs yourself. `ActiveJob::EncryptedArguments.reencrypt(arguments)` takes a job's stored `arguments` array. It returns the array under the current key, or `nil` when nothing has to change. Your code reads and writes the rows, because each queue stores its jobs in a different way.
4. Remove the old key.

If no key decrypts an argument, the job raises `ActiveJob::DeserializationError`.

## Limits

- The gem encrypts only the last argument. Do not put a secret in an earlier one.
- The gem does not encrypt error messages. If a job raises an error that contains the secret, the queue can store it.
- On Active Job's test adapter, the arguments stay in plain text so that test helpers and matchers can read them.
- The gem overrides three private methods of Active Job. Each version of the gem allows only the Rails versions that it was tested with.

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `rake spec` to run the tests. To test against one version of Rails, name its Gemfile: `BUNDLE_GEMFILE=gemfiles/rails_7.2.gemfile bundle exec rake spec`. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

To install this gem onto your local machine, run `bundle exec rake install`. To release a new version, update the version number in `version.rb`, and then run `bundle exec rake release`, which will create a git tag for the version, push git commits and the created tag, and push the `.gem` file to [rubygems.org](https://rubygems.org).

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/darronschall/activejob-encrypted_arguments.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
