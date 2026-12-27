## [Unreleased]

- **Breaking:** rename `KEY` to `ENVELOPE_KEY`, and `CIPHER` to `ENVELOPE_CIPHER`. Stored jobs do not change.
- Raise an `ArgumentError` when `reencrypt` gets anything but an array.
- Raise an `ArgumentError` when `encryptor_for` gets a key that is not 32 bytes.
- Correct the steps to rotate a key, so that a deploy in progress loses no jobs.

## [0.1.0] - 2026-12-27

- Encrypt a job's last argument where the queue stores it, and decrypt it when the job runs.
- Rotate keys, and move stored arguments onto the current key with `ActiveJob::EncryptedArguments.reencrypt`.
- Support Ruby 3.3 to 4.1, and Rails 7.2 to 8.1.
