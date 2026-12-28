# ActiveJob::EncryptedArguments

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

### Rotate the key

Use two deploys. While a deploy runs, old and new processes work side by side, and each one must be able to read what the other stores.

1. Make a new key. Deploy it as a previous key, so that every process can read it before any process uses it:

   ```ruby
   ActiveJob::EncryptedArguments.encryptor = ActiveJob::EncryptedArguments.encryptor_for(old_key, previous: [new_key])
   ```

2. When every process runs that deploy, swap the keys and deploy again. New jobs now use the new key, and jobs under the old key still run:

   ```ruby
   ActiveJob::EncryptedArguments.encryptor = ActiveJob::EncryptedArguments.encryptor_for(new_key, previous: [old_key])
   ```

3. Wait until no stored job uses the old key, or move the stored jobs yourself, as the next section shows.
4. Remove the old key.

### Move stored jobs to the new key

`ActiveJob::EncryptedArguments.reencrypt(arguments)` takes the array of arguments from a stored job. It returns the array under the current key, or `nil` when nothing has to change. Your code reads and writes the rows, because each queue stores its jobs in a different way.

Pass only the array. Some queues give you the whole serialized job, and the array is under its `"arguments"` key. In Solid Queue, for example, that is `job.arguments["arguments"]`. `reencrypt` raises an `ArgumentError` for anything but an array.

### Jobs that no key can read

If no key decrypts an argument, the job raises `ActiveJob::DeserializationError`. It does the same when the decrypted message does not have the form that the gem writes. If your `ApplicationJob` has `discard_on ActiveJob::DeserializationError`, a job whose key is missing is discarded, and its work is lost.

## Limits

- The gem encrypts only the last argument. Do not put a secret in an earlier one.
- The gem protects against a person who can read the queue, not one who can write to it. A job accepts a last argument in plain text, and an encrypted argument is not tied to its job, so a person with write access can forge arguments or copy them to another job.
- Code that subscribes to Active Job's notifications receives the job with its arguments decrypted, even with `log_arguments` set to `false`. This includes error trackers and performance monitors. Check what yours record.
- The gem does not encrypt error messages. If a job raises an error that contains the secret, the queue can store it.
- On Active Job's test adapter, the arguments stay in plain text so that test helpers and matchers can read them.
- The gem overrides three private methods of Active Job. Each version of the gem allows only the Rails versions that it was tested with.

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `rake spec` to run the tests. To test against one version of Rails, name its Gemfile: `BUNDLE_GEMFILE=gemfiles/rails_7.2.gemfile bundle exec rake spec`. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

To release a new version:

1. Change the version in `lib/activejob/encrypted_arguments/version.rb`, and run `bundle install`.
2. Give the changes in `CHANGELOG.md` a heading with the version and the date.
3. Merge the change into `main`, and push a tag of the version, such as `v0.2.0`.

GitHub Actions then runs the tests, publishes the gem to [RubyGems.org](https://rubygems.org), and creates the GitHub release.

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/collectiveidea/activejob-encrypted_arguments.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
