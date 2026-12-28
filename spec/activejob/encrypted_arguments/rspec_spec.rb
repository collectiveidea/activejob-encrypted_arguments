# frozen_string_literal: true

require "activejob/encrypted_arguments/rspec"

RSpec.describe "the encrypt_arguments matcher" do
  # @yield the body of the job's class, which defines `perform`
  # @return [Class] a job that includes the module
  def job_class(&body)
    stub_const("SecretJob", Class.new(ActiveJob::Base) { include ActiveJob::EncryptedArguments }).tap { |job| job.class_eval(&body) }
  end

  # @param message [String] the whole message of the failed expectation
  def fail_with(message)
    raise_error(RSpec::Expectations::ExpectationNotMetError, message)
  end

  let(:plain_text) { "the queue can store :token in plain text, because only the last argument is encrypted: take it as a keyword argument" }

  describe "passes a job that" do
    it "takes the arguments as keywords, required or optional" do
      expect(job_class { def perform(user_id, token:, pin: nil) = nil }).to encrypt_arguments(:token, :pin)
    end

    it "collects the arguments in a double splat" do
      expect(job_class { def perform(user_id, token:, **secrets) = nil }).to encrypt_arguments(:token, :secrets)
    end

    it "takes the argument last, required or optional", :aggregate_failures do
      expect(job_class { def perform(user_id, token) = nil }).to encrypt_arguments(:token)
      expect(job_class { def perform(user_id, token = nil) = nil }).to encrypt_arguments(:token)
      expect(job_class { def perform(*user_ids, token) = nil }).to encrypt_arguments(:token)
    end

    it "takes only a block or **nil after the argument", :aggregate_failures do
      expect(job_class { def perform(user_id, token, &block) = nil }).to encrypt_arguments(:token)
      expect(job_class { def perform(user_id, token, **nil) = nil }).to encrypt_arguments(:token)
    end

    it "is given as an instance, as RSpec's implicit subject is" do
      expect(job_class { def perform(user_id, token:) = nil }.new).to encrypt_arguments(:token)
    end

    it "inherits the module and perform" do
      expect(Class.new(job_class { def perform(user_id, token:) = nil })).to encrypt_arguments(:token)
    end
  end

  describe "fails a job that" do
    it "doesn't include the module" do
      stub_const("PlainJob", Class.new(ActiveJob::Base) { def perform(user_id, token:) = nil })

      expect { expect(PlainJob).to encrypt_arguments(:token) }
        .to fail_with("expected PlainJob to encrypt arguments :token, but it doesn't include ActiveJob::EncryptedArguments")
    end

    it "takes another argument after the named one" do
      [
        job_class { def perform(user_id, token, pin) = nil },
        job_class { def perform(user_id, token, pin = nil) = nil },
        job_class { def perform(user_id, token, *pins) = nil },
        job_class { def perform(user_id, token, pin:) = nil },
        job_class { def perform(user_id, token, force: false) = nil },
        job_class { def perform(user_id, token, **options) = nil }
      ].each do |job|
        expect { expect(job).to encrypt_arguments(:token) }
          .to fail_with("expected SecretJob to encrypt arguments :token, but #{plain_text}")
      end
    end

    it "collects the argument in a splat, because the gem encrypts only its last value" do
      expect { expect(job_class { def perform(user_id, *token) = nil }).to encrypt_arguments(:token) }
        .to fail_with("expected SecretJob to encrypt arguments :token, but #{plain_text}")
    end

    it "has no argument of that name, even if a splat can collect it" do
      [
        job_class { def perform(user_id, tokens:) = nil },
        job_class { def perform(user_id, **secrets) = nil },
        job_class { def perform(...) = nil },
        job_class { def perform = nil }
      ].each do |job|
        expect { expect(job).to encrypt_arguments(:token) }
          .to fail_with("expected SecretJob to encrypt arguments :token, but perform has no argument :token")
      end
    end

    it "encrypts only some of the arguments, and says what is wrong with each of the others" do
      expect { expect(job_class { def perform(token, pin:) = nil }).to encrypt_arguments(:pin, :token, :code) }
        .to fail_with("expected SecretJob to encrypt arguments :pin, :token, and :code, but #{plain_text}, and perform has no argument :code")
    end
  end

  # Checks the matcher's two rules against what the module stores.
  describe "what the queue stores for a job that passes" do
    around do |example|
      original = ActiveJob::EncryptedArguments.instance_variable_get(:@encryptor)
      ActiveJob::EncryptedArguments.encryptor = ActiveJob::EncryptedArguments.encryptor_for("k" * 32)
      example.run
    ensure
      ActiveJob::EncryptedArguments.encryptor = original
    end

    it "has the keywords encrypted, and the argument before them in plain text", :aggregate_failures do
      job = job_class { def perform(user_id, token:, **secrets) = nil }
      job.queue_adapter = :inline

      expect(job).to encrypt_arguments(:token, :secrets)
      expect(job.new(42, token: "tok_1", pin: "pin_1").serialize["arguments"]).to match [42, {"_encrypted" => a_kind_of(String)}]
    end

    it "has the last positional argument encrypted, and the one before it in plain text", :aggregate_failures do
      job = job_class { def perform(user_id, token) = nil }
      job.queue_adapter = :inline

      expect(job).to encrypt_arguments(:token)
      expect(job.new(42, "tok_1").serialize["arguments"]).to match [42, {"_encrypted" => a_kind_of(String)}]
    end
  end

  it "refuses negation, because a misspelled name would pass" do
    expect { expect(job_class { def perform(user_id, token:) = nil }).not_to encrypt_arguments(:user_id) }
      .to raise_error(NotImplementedError, "encrypt_arguments doesn't support negation")
  end

  it "refuses an empty list of names, because every job would pass" do
    expect { encrypt_arguments }.to raise_error(ArgumentError, "encrypt_arguments needs the name of at least one argument")
  end
end
