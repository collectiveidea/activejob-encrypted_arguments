## [Unreleased]

## [0.3.0] - 2026-12-28

- Raise `ActiveJob::DeserializationError` for a job whose message is not an encrypted one-item array, as for a message that no key decrypts. Only a job that 0.1.0 stored, or a forged one, can hold such a message.
- Add `transitional:` to `encryptor_for`, for the first of the two deploys that rotate a key. The new key is then always the key, and the old one always a previous key. `reencrypt` raises an error while it is on.
- Add `ActiveJob::EncryptedArguments.transitional?`.
- Correct the steps to rotate a key: check for jobs under the old key only after every process runs the second deploy.
- Add an optional part for GoodJob, loaded with `require "activejob/encrypted_arguments/good_job"`. The rake task `encrypted_arguments:good_job:reencrypt` moves the stored jobs onto the current key, and the dashboard shows an encrypted argument as `[ENCRYPTED]`.
- Add an RSpec matcher, `encrypt_arguments`, that checks that a job encrypts the arguments you name. Load it with `require "activejob/encrypted_arguments/rspec"`.

## [0.2.0] - 2026-12-27

The first version on RubyGems.

- **Breaking:** encrypt the last argument inside a one-item array, so that a hash with a `"_rails"` key survives. This version can't read jobs that 0.1.0 stored encrypted. Before you upgrade, let the queue run out of them.
- **Breaking:** rename `KEY` to `ENVELOPE_KEY`, and `CIPHER` to `ENVELOPE_CIPHER`.
- Raise an `ArgumentError` when `reencrypt` gets anything but an array.
- Raise an `ArgumentError` when `encryptor_for` gets a key that is not 32 bytes.
- Correct the steps to rotate a key, so that a deploy in progress loses no jobs.

## [0.1.0] - 2026-12-27

- Encrypt a job's last argument where the queue stores it, and decrypt it when the job runs.
- Rotate keys, and move stored arguments onto the current key with `ActiveJob::EncryptedArguments.reencrypt`.
- Support Ruby 3.3 to 4.1, and Rails 7.2 to 8.1.
