# frozen_string_literal: true

require "active_job"
require "active_support/message_encryptor"
require_relative "encrypted_arguments/version"

module ActiveJob
  # Encrypts a job's last argument, its "secret bag", where the queue stores
  # it, and decrypts it when the job runs. The arguments before it are stored
  # as given, so they stay readable and searchable wherever the queue shows a
  # job: a mail keeps its mailer, action and delivery method in the clear and
  # encrypts the hash of arguments its method was called with.
  #
  # A job opts in by including the module, and keeps its arguments out of its
  # log lines too, since Active Job logs a job's arguments as the job holds
  # them, decrypted:
  #
  #   class SensitiveJob < ApplicationJob
  #     include ActiveJob::EncryptedArguments
  #
  #     self.log_arguments = false
  #
  #     def perform(record_id, secrets) = ...
  #   end
  #
  # The stored last argument is `{"_encrypted" => message}`, where the message
  # is {.encryptor}'s encryption of a one-item array: the argument as Active Job
  # serialized it. The array is there because Active Support takes a hash with a
  # "_rails" key for its own metadata, and would unwrap an argument that has one.
  # A job on Active Job's test adapter keeps its arguments as given, since its
  # matchers read them there.
  #
  # The app supplies {.encryptor}, built with {.encryptor_for}, and rotates its
  # key in two deploys, as Rails does. In the first, the encryptor is
  # `transitional`: every process can read with the new key, and the old one
  # still encrypts. In the second, the new key encrypts. Once every process
  # runs the second, {.reencrypt} moves the stored messages onto the new key.
  # The old key can go when none is left under it.
  #
  # Overrides three private methods of Active Job: `serialize_arguments`,
  # `deserialize_arguments`, and `serialize_arguments_if_needed`. The gemspec
  # caps the Active Job version, because a release that moves them would store
  # the arguments in the clear.
  module EncryptedArguments
    # The one key of the hash a stored message sits under. Every hash Active
    # Job serializes carries an `_aj_` marker key of its own, so a hash holding
    # this key alone is never a job's own.
    ENVELOPE_KEY = "_encrypted"

    # The cipher every job key encrypts with.
    ENVELOPE_CIPHER = "aes-256-gcm"

    # An encryptor whose newest key only decrypts. Its class is what tells it
    # apart, since an encryptor doesn't show its keys.
    class TransitionalEncryptor < ActiveSupport::MessageEncryptor; end
    private_constant :TransitionalEncryptor

    class << self
      # @return [ActiveSupport::MessageEncryptor, nil]
      attr_writer :encryptor

      # @return [ActiveSupport::MessageEncryptor] the encryptor every opted-in
      #   job's last argument is encrypted with, its previous keys rotated in
      # @raise [RuntimeError] when the app hasn't set one
      def encryptor
        @encryptor or raise "ActiveJob::EncryptedArguments.encryptor isn't set: set it, built with .encryptor_for, " \
          "before a job that includes the module is queued or run"
      end

      # An encryptor of the shape the module expects: {ENVELOPE_CIPHER}, and JSON for
      # what it encrypts. JSON is set here rather than left to the default,
      # which an encryptor built before Rails' `after_initialize` applies
      # `message_serializer` takes as Marshal, and a decrypt would then run
      # `Marshal.load` on whatever the message holds. Rotations inherit both.
      #
      # @param key [String] the current key, 32 bytes
      # @param previous [Array<String>] the keys before it, newest first, still
      #   decrypted with
      # @param transitional [Boolean] whether the first previous key encrypts
      #   in place of the current one, which then only decrypts: on for the
      #   first of a rotation's two deploys, while some processes can't yet
      #   read with the current key
      # @return [ActiveSupport::MessageEncryptor]
      # @raise [ArgumentError] when any of the keys isn't 32 bytes, or when
      #   transitional without a previous key to encrypt with
      def encryptor_for(key, previous: [], transitional: false)
        keys = [key, *previous]
        key_bytes = ActiveSupport::MessageEncryptor.key_len(ENVELOPE_CIPHER)
        unless keys.all? { |candidate| candidate.bytesize == key_bytes }
          raise ArgumentError, "every key must be #{key_bytes} bytes; unpack a hex key with [hex].pack(\"H*\")"
        end

        raise ArgumentError, "a transitional encryptor needs a previous key to encrypt with" if transitional && previous.empty?

        keys[0..1] = keys[0..1].reverse if transitional
        encrypting_key, *other_keys = keys
        encryptor_class = transitional ? TransitionalEncryptor : ActiveSupport::MessageEncryptor
        encryptor_class.new(encrypting_key, cipher: ENVELOPE_CIPHER, serializer: :json).tap do |encryptor|
          other_keys.each { |other_key| encryptor.rotate(other_key) }
        end
      end

      # @return [Boolean] whether {.encryptor} was built `transitional`, so that
      #   a previous key still encrypts
      # @raise [RuntimeError] (see .encryptor)
      def transitional?
        encryptor.is_a?(TransitionalEncryptor)
      end

      # @param serialized [Array] Active Job's serialized arguments
      # @return [Array] the same, the last one encrypted under {ENVELOPE_KEY}
      def encrypt(serialized)
        return serialized if serialized.empty?

        [*serialized[...-1], {ENVELOPE_KEY => encryptor.encrypt_and_sign([serialized.last])}]
      end

      # @param stored [Array] stored arguments, the last one encrypted or not
      # @param on_rotation [Proc, nil] called when a key other than the one
      #   that encrypts decrypted it
      # @return [Array] Active Job's serialized arguments
      # @raise [ActiveSupport::MessageEncryptor::InvalidMessage] when no key,
      #   current or rotated, decrypts the last argument, or when what it holds
      #   isn't a one-item array
      def decrypt(stored, on_rotation: nil)
        return stored unless encrypted?(stored)

        message = stored.last.fetch(ENVELOPE_KEY)
        content = encryptor.decrypt_and_verify(message, on_rotation:) if message.is_a?(String)
        case content
        in [last] then [*stored[...-1], last]
        else raise ActiveSupport::MessageEncryptor::InvalidMessage, "expected an encrypted one-item array"
        end
      end

      # @param stored [Array] stored arguments
      # @return [Array, nil] the same encrypted under the current key, when a
      #   rotated-out key is what decrypts them; nil when nothing needs to move
      # @raise [ArgumentError] when given anything but an array, such as the
      #   whole serialized job, since nil would say it doesn't need its old key
      # @raise [RuntimeError] (see .ensure_current_key_encrypts!)
      # @raise [ActiveSupport::MessageEncryptor::InvalidMessage] (see .decrypt)
      def reencrypt(stored)
        raise ArgumentError, "expected a job's stored arguments, an Array, but got #{stored.class}" unless stored.is_a?(Array)
        ensure_current_key_encrypts!

        rotated = false
        serialized = decrypt(stored, on_rotation: -> { rotated = true })
        encrypt(serialized) if rotated
      end

      # @api private
      # @return [void]
      # @raise [RuntimeError] while {.transitional?}, since re-encrypting would
      #   move the arguments back to the previous key
      def ensure_current_key_encrypts!
        raise "can't re-encrypt while the encryptor is transitional: a previous key still encrypts" if transitional?
      end

      # @param stored [Object] stored arguments
      # @return [Boolean] whether the last of them is encrypted
      def encrypted?(stored)
        stored.is_a?(Array) && stored.last.is_a?(Hash) && stored.last.keys == [ENVELOPE_KEY]
      end
    end

    private

    # @param arguments [Array] the job's arguments
    # @return [Array] serialized, the last one encrypted unless the job is on
    #   Active Job's test adapter
    def serialize_arguments(arguments)
      serialized = super
      return serialized if self.class.queue_adapter.is_a?(ActiveJob::QueueAdapters::TestAdapter)

      EncryptedArguments.encrypt(serialized)
    end

    # Active Job stores again, as it read them, the arguments of a job read back
    # whose arguments never loaded: a retry after an argument couldn't be read
    # (a record during an outage), among others. That copy is the ciphertext
    # the worker picked up, under a key {.reencrypt} may have moved the row off
    # since, which the retry would write back after the step that said the key
    # could go. So it is encrypted again, under the key that encrypts now. A
    # message {.decrypt} can't read, and arguments stored as given, are stored
    # as they were.
    #
    # @param arguments [Array] the job's arguments, when they loaded
    # @return [Array] what Active Job stores
    def serialize_arguments_if_needed(arguments)
      return super unless EncryptedArguments.encrypted?(@serialized_arguments)

      EncryptedArguments.encrypt(EncryptedArguments.decrypt(@serialized_arguments))
    rescue ActiveSupport::MessageEncryptor::InvalidMessage
      @serialized_arguments
    end

    # A message {.decrypt} can't read fails as every other argument that can't be
    # loaded does, so whatever reads a job leniently (a queue's dashboard
    # discarding it) still can.
    #
    # @param serialized_args [Array] stored arguments
    # @return [Array] the job's arguments
    # @raise [ActiveJob::DeserializationError] when {.decrypt} can't read the last one
    def deserialize_arguments(serialized_args)
      super(EncryptedArguments.decrypt(serialized_args))
    rescue ActiveSupport::MessageEncryptor::InvalidMessage
      raise DeserializationError
    end
  end
end
