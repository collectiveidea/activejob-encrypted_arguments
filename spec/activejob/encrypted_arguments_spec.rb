# frozen_string_literal: true

require "securerandom"

RSpec.describe ActiveJob::EncryptedArguments do
  it "has a version number" do
    expect(described_class::VERSION).not_to be_nil
  end

  let(:old_key) { SecureRandom.bytes(32) }
  let(:new_key) { SecureRandom.bytes(32) }
  let(:token) { "tok_#{SecureRandom.hex(12)}" }

  # A job that opts in, on an adapter other than the test one; serializing it
  # enqueues nothing.
  let(:job_class) do
    Class.new(ActiveJob::Base) do
      include ActiveJob::EncryptedArguments

      self.queue_adapter = :inline

      def perform(name, token:) = [name, token]
    end
  end

  # Active Job's own serialization of the last argument, the keyword flag included.
  let(:serialized_last) { ActiveJob::Arguments.serialize(SecretJob.new("UnlocksMailer", token:).arguments).last }

  # Built apart from the module, so a reader can't follow a change to what the
  # module writes.
  #
  # @param stored [Array] stored arguments
  # @param key [String]
  # @return [Object] the last one, decrypted with that key and no other
  def last_under(stored, key)
    ActiveSupport::MessageEncryptor.new(key, cipher: "aes-256-gcm", serializer: :json).decrypt_and_verify(stored.last.fetch(described_class::KEY))
  end

  # @param stored [Array] stored arguments
  # @return [ActiveJob::Base] the job read back from them, its arguments loaded
  def read_back(stored)
    ActiveJob::Base.deserialize(job_class.new("UnlocksMailer", token:).serialize.merge("job_class" => "SecretJob", "arguments" => stored))
      .tap { |job| job.send(:deserialize_arguments_if_needed) }
  end

  before { stub_const("SecretJob", job_class) }

  around do |example|
    original = described_class.instance_variable_get(:@encryptor)
    described_class.encryptor = described_class.encryptor_for(old_key)
    example.run
  ensure
    described_class.encryptor = original
  end

  describe "a job that opts in" do
    let(:stored) { SecretJob.new("UnlocksMailer", token:).serialize["arguments"] }

    it "stores the arguments before the last as given, and the last encrypted", :aggregate_failures do
      expect(stored).to match ["UnlocksMailer", {described_class::KEY => a_kind_of(String)}]
      expect(stored.to_json).not_to include(token)
    end

    it "encrypts the last under the encryptor's key" do
      expect(last_under(stored, old_key)).to eq serialized_last
    end

    it "reads them back as given, a keyword argument still a keyword argument", :aggregate_failures do
      job = ActiveJob::Base.deserialize(SecretJob.new("UnlocksMailer", token:).serialize)

      expect(job.perform_now).to eq ["UnlocksMailer", token]
      expect(job.arguments).to eq ["UnlocksMailer", {token:}]
    end

    it "reads and runs arguments it finds stored as given" do
      plain = ActiveJob::Arguments.serialize(SecretJob.new("UnlocksMailer", token:).arguments)

      expect(read_back(plain).perform_now).to eq ["UnlocksMailer", token]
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

    # A message under the right key that Marshal wrote: reading it would run
    # Marshal.load on whatever it holds.
    it "refuses a message that isn't JSON, even under the key" do
      marshalled = ActiveSupport::MessageEncryptor.new(old_key, cipher: described_class::CIPHER, serializer: :marshal).encrypt_and_sign(serialized_last)

      expect { read_back(["UnlocksMailer", {described_class::KEY => marshalled}]) }.to raise_error(ActiveJob::DeserializationError)
    end
  end

  # Active Job's test helpers and the mail matchers read the arguments there.
  it "keeps the arguments as given on Active Job's test adapter" do
    job_class.queue_adapter = :test
    job = SecretJob.new("UnlocksMailer", token:)

    expect(job.serialize["arguments"]).to eq ActiveJob::Arguments.serialize(job.arguments)
  end

  it "leaves a job that doesn't opt in alone" do
    job = Class.new(ActiveJob::Base) { self.queue_adapter = :inline }.new("UnlocksMailer", token:)

    expect(job.serialize["arguments"]).to eq ActiveJob::Arguments.serialize(job.arguments)
  end

  # The new key becomes the encryptor's and the old one is rotated in.
  context "when the key is rotated" do
    let!(:under_old_key) { SecretJob.new("UnlocksMailer", token:).serialize["arguments"] }

    before { described_class.encryptor = described_class.encryptor_for(new_key, previous: [old_key]) }

    it "reads a job stored under the old key" do
      expect(read_back(under_old_key).arguments).to eq ["UnlocksMailer", {token:}]
    end

    it "stores a job under the new key, which reads it alone" do
      stored = SecretJob.new("UnlocksMailer", token:).serialize["arguments"]

      expect(last_under(stored, new_key)).to eq serialized_last
    end

    # A worker that read the job before a run of the re-encrypt step, and
    # whose load of its arguments then failed, stores them again on its retry.
    describe "a job read back whose arguments never loaded" do
      let(:unloaded) { ActiveJob::Base.deserialize(job_class.new("UnlocksMailer", token:).serialize.merge("job_class" => "SecretJob", "arguments" => under_old_key)) }

      it "is stored again under the new key" do
        expect(last_under(unloaded.serialize["arguments"], new_key)).to eq serialized_last
      end

      it "is stored again as it was when no key decrypts it" do
        described_class.encryptor = described_class.encryptor_for(SecureRandom.bytes(32))

        expect(unloaded.serialize["arguments"]).to eq under_old_key
      end

      it "is stored again as given when its arguments were stored as given" do
        plain = ActiveJob::Arguments.serialize(SecretJob.new("UnlocksMailer", token:).arguments)
        job = ActiveJob::Base.deserialize(unloaded.serialize.merge("arguments" => plain))

        expect(job.serialize["arguments"]).to eq plain
      end
    end

    describe ".reencrypt" do
      it "moves a job stored under the old key onto the new one", :aggregate_failures do
        moved = described_class.reencrypt(under_old_key)

        expect(moved.first).to eq "UnlocksMailer"
        expect(last_under(moved, new_key)).to eq serialized_last
      end

      it "leaves a job already under the new key" do
        expect(described_class.reencrypt(SecretJob.new("UnlocksMailer", token:).serialize["arguments"])).to be_nil
      end

      it "leaves arguments stored as given" do
        expect(described_class.reencrypt(["UnlocksMailer"])).to be_nil
      end
    end
  end

  describe ".encrypted?" do
    it "is the last argument under the key" do
      expect(described_class.encrypted?(described_class.encrypt(["UnlocksMailer", token]))).to be true
    end

    it "isn't a job's own hash under the same key, which Active Job marks" do
      expect(described_class.encrypted?(ActiveJob::Arguments.serialize([{described_class::KEY => token}]))).to be false
    end

    it "isn't arguments in the clear" do
      expect(described_class.encrypted?(ActiveJob::Arguments.serialize(["UnlocksMailer", token]))).to be false
    end
  end

  describe ".encryptor" do
    it "says it isn't set, rather than failing on nil" do
      described_class.encryptor = nil

      expect { SecretJob.new("UnlocksMailer", token:).serialize }.to raise_error(RuntimeError,
        "ActiveJob::EncryptedArguments.encryptor isn't set: set it, built with .encryptor_for, before a job that includes the module is queued or run")
    end

    # One job swapping the encryptor would swap it for every job in the process.
    it "is the module's alone, with no reader or writer on a job" do
      expect(SecretJob.new).not_to respond_to(:encryptor, :encryptor=)
    end
  end

  # The module overrides private methods of Active Job's; an upgrade that moves
  # them would leave it overriding nothing.
  it "overrides the private methods Active Job serializes a job's arguments through", :aggregate_failures do
    overridden = %i[serialize_arguments deserialize_arguments serialize_arguments_if_needed]

    expect(ActiveJob::Core.private_instance_methods(false)).to include(*overridden)
    expect(overridden.map { |name| job_class.instance_method(name).owner }).to all(eq described_class)
  end
end
