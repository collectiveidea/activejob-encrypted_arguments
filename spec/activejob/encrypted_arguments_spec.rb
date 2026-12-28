# frozen_string_literal: true

require "securerandom"

RSpec.describe ActiveJob::EncryptedArguments do
  let(:old_key) { SecureRandom.bytes(32) }
  let(:new_key) { SecureRandom.bytes(32) }
  let(:token) { "tok_#{SecureRandom.hex(12)}" }

  # A job that opts in, on an adapter other than the test one; serializing it
  # enqueues nothing.
  let(:job_class) do
    Class.new(ActiveJob::Base) do
      include ActiveJob::EncryptedArguments

      self.queue_adapter = :inline

      def perform(mailer, action, token:) = [mailer, action, token]
    end
  end

  # Active Job's own serialization of the last argument, the keyword flag included.
  let(:serialized_last) { ActiveJob::Arguments.serialize(SecretJob.new("UnlocksMailer", "unlock", token:).arguments).last }

  # Built apart from the module, so a reader can't follow a change to what the
  # module writes.
  #
  # @param stored [Array] stored arguments
  # @param key [String]
  # @return [Array] what the last one holds, decrypted with that key and no other
  def last_under(stored, key)
    ActiveSupport::MessageEncryptor.new(key, cipher: "aes-256-gcm", serializer: :json).decrypt_and_verify(stored.last.fetch("_encrypted"))
  end

  # @param stored [Array] stored arguments
  # @return [ActiveJob::Base] the job read back from them, its arguments loaded
  def read_back(stored)
    ActiveJob::Base.deserialize(SecretJob.new.serialize.merge("arguments" => stored))
      .tap { |job| job.send(:deserialize_arguments_if_needed) }
  end

  # @param key [String] a key the encryptor reads with
  def expect_marshal_refused(key)
    marshalled = ActiveSupport::MessageEncryptor.new(key, cipher: "aes-256-gcm", serializer: :marshal).encrypt_and_sign([serialized_last])
    allow(Marshal).to receive(:load).and_call_original

    expect { read_back(["UnlocksMailer", "unlock", {"_encrypted" => marshalled}]) }.to raise_error(ActiveJob::DeserializationError) do |error|
      expect(error.cause).to be_a ActiveSupport::MessageEncryptor::InvalidMessage
    end
    expect(Marshal).not_to have_received(:load)
  end

  before { stub_const("SecretJob", job_class) }

  it "has a version number" do
    expect(described_class::VERSION).to match(/\A\d+\.\d+\.\d+/)
  end

  around do |example|
    original = described_class.instance_variable_get(:@encryptor)
    described_class.encryptor = described_class.encryptor_for(old_key)
    example.run
  ensure
    described_class.encryptor = original
  end

  describe "a job that opts in" do
    let(:stored) { SecretJob.new("UnlocksMailer", "unlock", token:).serialize["arguments"] }

    # The key is spelled out: jobs already in a queue are stored under it, so a
    # version of the gem that renamed it couldn't read them.
    it "stores the arguments before the last as given, and the last encrypted", :aggregate_failures do
      expect(stored).to match ["UnlocksMailer", "unlock", {"_encrypted" => a_kind_of(String)}]
      expect(stored.to_json).not_to include(token)
    end

    it "encrypts the last under the encryptor's key" do
      expect(last_under(stored, old_key)).to eq [serialized_last]
    end

    it "reads them back as given, a keyword argument still a keyword argument", :aggregate_failures do
      job = ActiveJob::Base.deserialize(SecretJob.new("UnlocksMailer", "unlock", token:).serialize)

      expect(job.perform_now).to eq ["UnlocksMailer", "unlock", token]
      expect(job.arguments).to eq ["UnlocksMailer", "unlock", {token:}]
    end

    # Active Support keeps a message's expiry and purpose under this key.
    it "reads back a last argument with a _rails key of its own", :aggregate_failures do
      [{"_rails" => {"data" => "swapped"}}, {"token" => token, "_rails" => 1}, {_rails: {exp: "2020-01-01T00:00:00Z"}}].each do |last|
        stored = SecretJob.new("UnlocksMailer", last).serialize["arguments"]

        expect(read_back(stored).arguments).to eq ["UnlocksMailer", last]
      end
    end

    it "reads and runs arguments it finds stored as given" do
      plain = ActiveJob::Arguments.serialize(SecretJob.new("UnlocksMailer", "unlock", token:).arguments)

      expect(read_back(plain).perform_now).to eq ["UnlocksMailer", "unlock", token]
    end

    it "stores no arguments as none" do
      expect(SecretJob.new.serialize["arguments"]).to eq []
    end

    # The queue's dashboard discards a job it can't load by rescuing this.
    it "fails to load arguments no key decrypts as any argument that can't be loaded does", :aggregate_failures do
      under_old_key = stored
      described_class.encryptor = described_class.encryptor_for(new_key)

      expect { read_back(under_old_key) }.to raise_error(ActiveJob::DeserializationError) do |error|
        expect(error.cause).to be_a ActiveSupport::MessageEncryptor::InvalidMessage
      end
    end

    {
      "a hash" => {"token" => "abc"},
      "a string" => "abc",
      "a number" => 42,
      "nil" => nil,
      "an empty array" => [],
      "an array of two items" => ["abc", "def"]
    }.each do |shape, value|
      it "fails to load a message that holds #{shape}, as it does one no key decrypts", :aggregate_failures do
        message = described_class.encryptor.encrypt_and_sign(value)

        expect { read_back(["UnlocksMailer", "unlock", {"_encrypted" => message}]) }.to raise_error(ActiveJob::DeserializationError) do |error|
          expect(error.cause).to be_a ActiveSupport::MessageEncryptor::InvalidMessage
        end
      end
    end

    it "fails to load a message that isn't a string, as it does one no key decrypts", :aggregate_failures do
      [42, true, nil, {"a" => 1}, ["abc"]].each do |message|
        expect { read_back(["UnlocksMailer", "unlock", {"_encrypted" => message}]) }.to raise_error(ActiveJob::DeserializationError)
      end
    end

    it "refuses a message Marshal wrote, even under the key, without loading it", :aggregate_failures do
      expect_marshal_refused(old_key)
    end
  end

  # Active Job's test helpers and the mail matchers read the arguments there.
  it "keeps the arguments as given on Active Job's test adapter" do
    job_class.queue_adapter = :test
    job = SecretJob.new("UnlocksMailer", "unlock", token:)

    expect(job.serialize["arguments"]).to eq ActiveJob::Arguments.serialize(job.arguments)
  end

  it "leaves a job that doesn't opt in alone" do
    job = Class.new(ActiveJob::Base) { self.queue_adapter = :inline }.new("UnlocksMailer", "unlock", token:)

    expect(job.serialize["arguments"]).to eq ActiveJob::Arguments.serialize(job.arguments)
  end

  # The new key becomes the encryptor's and the old one is rotated in.
  context "when the key is rotated" do
    let!(:under_old_key) { SecretJob.new("UnlocksMailer", "unlock", token:).serialize["arguments"] }

    before { described_class.encryptor = described_class.encryptor_for(new_key, previous: [old_key]) }

    it "reads a job stored under the old key" do
      expect(read_back(under_old_key).arguments).to eq ["UnlocksMailer", "unlock", {token:}]
    end

    it "reads a job stored under any of several old keys" do
      described_class.encryptor = described_class.encryptor_for(new_key, previous: [SecureRandom.bytes(32), old_key])

      expect(read_back(under_old_key).arguments).to eq ["UnlocksMailer", "unlock", {token:}]
    end

    it "refuses a message Marshal wrote under the old key too, without loading it", :aggregate_failures do
      expect_marshal_refused(old_key)
    end

    it "stores a job under the new key, which reads it alone" do
      stored = SecretJob.new("UnlocksMailer", "unlock", token:).serialize["arguments"]

      expect(last_under(stored, new_key)).to eq [serialized_last]
    end

    # A worker that read the job before a run of the re-encrypt step, and
    # whose load of its arguments then failed, stores them again on its retry.
    describe "a job read back whose arguments never loaded" do
      let(:unloaded) { ActiveJob::Base.deserialize(SecretJob.new.serialize.merge("arguments" => under_old_key)) }

      it "is stored again with its last argument under the new key, and the ones before it as given", :aggregate_failures do
        stored = unloaded.serialize["arguments"]

        expect(stored[...-1]).to eq ["UnlocksMailer", "unlock"]
        expect(last_under(stored, new_key)).to eq [serialized_last]
      end

      it "is stored again as it was when no key decrypts it" do
        described_class.encryptor = described_class.encryptor_for(SecureRandom.bytes(32))

        expect(unloaded.serialize["arguments"]).to eq under_old_key
      end

      it "is stored again as given when its arguments were stored as given" do
        plain = ActiveJob::Arguments.serialize(SecretJob.new("UnlocksMailer", "unlock", token:).arguments)
        job = ActiveJob::Base.deserialize(unloaded.serialize.merge("arguments" => plain))

        expect(job.serialize["arguments"]).to eq plain
      end
    end

    describe ".reencrypt" do
      it "moves a job stored under the old key onto the new one", :aggregate_failures do
        moved = described_class.reencrypt(under_old_key)

        expect(moved[...-1]).to eq ["UnlocksMailer", "unlock"]
        expect(last_under(moved, new_key)).to eq [serialized_last]
      end

      it "returns nil for a job already under the new key" do
        expect(described_class.reencrypt(SecretJob.new("UnlocksMailer", "unlock", token:).serialize["arguments"])).to be_nil
      end

      it "returns nil for arguments stored as given" do
        plain = ActiveJob::Arguments.serialize(SecretJob.new("UnlocksMailer", "unlock", token:).arguments)

        expect(described_class.reencrypt(plain)).to be_nil
      end

      it "refuses the whole serialized job, rather than reporting nothing to move" do
        serialized_job = SecretJob.new.serialize.merge("arguments" => under_old_key)

        expect { described_class.reencrypt(serialized_job) }
          .to raise_error(ArgumentError, "expected a job's stored arguments, an Array, but got Hash")
      end

      it "raises when no key decrypts the arguments, rather than reporting nothing to move" do
        described_class.encryptor = described_class.encryptor_for(new_key)

        expect { described_class.reencrypt(under_old_key) }.to raise_error(ActiveSupport::MessageEncryptor::InvalidMessage)
      end

      it "raises for a message under the old key that holds another shape, rather than moving it" do
        message = described_class.encryptor_for(old_key).encrypt_and_sign({"token" => token})

        expect { described_class.reencrypt(["UnlocksMailer", {"_encrypted" => message}]) }
          .to raise_error(ActiveSupport::MessageEncryptor::InvalidMessage, "expected an encrypted one-item array")
      end
    end
  end

  describe ".encrypted?" do
    it "is true when the last argument is encrypted" do
      expect(described_class.encrypted?(described_class.encrypt(["UnlocksMailer", token]))).to be true
    end

    it "is false for a job's own hash under the same key, which Active Job marks" do
      expect(described_class.encrypted?(ActiveJob::Arguments.serialize([{described_class::ENVELOPE_KEY => token}]))).to be false
    end

    it "is false for arguments in the clear" do
      expect(described_class.encrypted?(ActiveJob::Arguments.serialize(["UnlocksMailer", token]))).to be false
    end

    it "is false for anything but an array of arguments", :aggregate_failures do
      expect(described_class.encrypted?(nil)).to be false
      expect(described_class.encrypted?({"_encrypted" => token})).to be false
      expect(described_class.encrypted?([])).to be false
    end
  end

  describe ".encryptor_for" do
    let(:wrong_length) { "every key must be 32 bytes; unpack a hex key with [hex].pack(\"H*\")" }

    it "refuses a key still written in hex" do
      expect { described_class.encryptor_for(SecureRandom.hex(32)) }.to raise_error(ArgumentError, wrong_length)
    end

    it "refuses a previous key of the wrong length, which no job would show until it fell back to it" do
      expect { described_class.encryptor_for(new_key, previous: [old_key, SecureRandom.bytes(16)]) }
        .to raise_error(ArgumentError, wrong_length)
    end
  end

  describe ".encryptor" do
    let(:unset_message) { "ActiveJob::EncryptedArguments.encryptor isn't set: set it, built with .encryptor_for, before a job that includes the module is queued or run" }

    it "says it isn't set when a job is queued" do
      described_class.encryptor = nil

      expect { SecretJob.new("UnlocksMailer", "unlock", token:).serialize }.to raise_error(RuntimeError, unset_message)
    end

    # An app that discards jobs on a DeserializationError would lose every job
    # to a missing setting.
    it "says it isn't set when a job is run, rather than failing as a job that can't be loaded" do
      stored = SecretJob.new("UnlocksMailer", "unlock", token:).serialize["arguments"]
      described_class.encryptor = nil

      expect { read_back(stored) }.to raise_error(RuntimeError, unset_message)
    end

    # One job swapping the encryptor would swap it for every job in the process.
    it "is the module's alone, with no reader or writer on a job or its class", :aggregate_failures do
      expect(SecretJob).not_to respond_to(:encryptor, :encryptor=)
      expect(SecretJob.new).not_to respond_to(:encryptor, :encryptor=)
    end
  end

  # The module overrides private methods of Active Job's; an upgrade that moves
  # them would leave it overriding nothing.
  it "overrides the private methods Active Job serializes a job's arguments through, and keeps them private", :aggregate_failures do
    overridden = %i[serialize_arguments deserialize_arguments serialize_arguments_if_needed]

    expect(ActiveJob::Core.private_instance_methods(false)).to include(*overridden)
    expect(overridden.map { |name| job_class.instance_method(name).owner }).to all(eq described_class)
    expect(job_class.private_instance_methods).to include(*overridden)
  end
end
