# frozen_string_literal: true

require "activejob/encrypted_arguments/rspec"

RSpec.describe "the encrypt_arguments matcher" do
  # @yield the body of the job's class, which defines `perform`
  # @return [Class] a job that includes the module
  def job_class(&body)
    stub_const("SecretJob", Class.new(ActiveJob::Base) { include ActiveJob::EncryptedArguments }).tap { |job| job.class_eval(&body) }
  end

  # @param message [String] the whole message the expectation fails with
  def fail_with(message)
    raise_error(RSpec::Expectations::ExpectationNotMetError, message)
  end

  let(:plain_text) { "the queue can store :token in plain text, because only the last argument is encrypted: take it as a keyword argument" }

  describe "a job it passes" do
    it "takes the arguments as keywords, required or optional" do
      expect(job_class { def perform(user_id, token:, pin: nil) = nil }).to encrypt_arguments(:token, :pin)
    end

    it "collects them in a double splat" do
      expect(job_class { def perform(user_id, token:, **secrets) = nil }).to encrypt_arguments(:token, :secrets)
    end

    it "takes the argument last, required or optional", :aggregate_failures do
      expect(job_class { def perform(user_id, token) = nil }).to encrypt_arguments(:token)
      expect(job_class { def perform(user_id, token = nil) = nil }).to encrypt_arguments(:token)
      expect(job_class { def perform(*user_ids, token) = nil }).to encrypt_arguments(:token)
    end

    it "takes nothing the queue stores after it", :aggregate_failures do
      expect(job_class { def perform(user_id, token, &block) = nil }).to encrypt_arguments(:token)
      expect(job_class { def perform(user_id, token, **nil) = nil }).to encrypt_arguments(:token)
    end

    it "is an instance, such as an implicit subject" do
      expect(job_class { def perform(user_id, token:) = nil }.new).to encrypt_arguments(:token)
    end

    it "inherits the module and perform" do
      expect(Class.new(job_class { def perform(user_id, token:) = nil })).to encrypt_arguments(:token)
    end
  end

  describe "a job it fails" do
    it "doesn't include the module" do
      stub_const("PlainJob", Class.new(ActiveJob::Base) { def perform(user_id, token:) = nil })

      expect { expect(PlainJob).to encrypt_arguments(:token) }
        .to fail_with("expected PlainJob to encrypt arguments :token, but it doesn't include ActiveJob::EncryptedArguments")
    end

    it "takes another argument after it" do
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

    it "collects the argument in a splat, of which only the last is encrypted" do
      expect { expect(job_class { def perform(user_id, *token) = nil }).to encrypt_arguments(:token) }
        .to fail_with("expected SecretJob to encrypt arguments :token, but #{plain_text}")
    end

    it "has no argument of that name, even where a splat would take it" do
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

    it "encrypts only some of them, and says what is wrong with each of the others" do
      expect { expect(job_class { def perform(token, pin:) = nil }).to encrypt_arguments(:pin, :token, :code) }
        .to fail_with("expected SecretJob to encrypt arguments :pin, :token, and :code, but #{plain_text}, and perform has no argument :code")
    end
  end

  # Ties both rules the matcher reads a signature by to what the module stores.
  describe "a job it passes, once serialized" do
    around do |example|
      original = ActiveJob::EncryptedArguments.instance_variable_get(:@encryptor)
      ActiveJob::EncryptedArguments.encryptor = ActiveJob::EncryptedArguments.encryptor_for("k" * 32)
      example.run
    ensure
      ActiveJob::EncryptedArguments.encryptor = original
    end

    it "has its keywords encrypted, and no argument before them", :aggregate_failures do
      job = job_class { def perform(user_id, token:, **secrets) = nil }
      job.queue_adapter = :inline

      expect(job).to encrypt_arguments(:token, :secrets)
      expect(job.new(42, token: "tok_1", pin: "pin_1").serialize["arguments"]).to match [42, {"_encrypted" => a_kind_of(String)}]
    end

    it "has its last positional argument encrypted, and none before it", :aggregate_failures do
      job = job_class { def perform(user_id, token) = nil }
      job.queue_adapter = :inline

      expect(job).to encrypt_arguments(:token)
      expect(job.new(42, "tok_1").serialize["arguments"]).to match [42, {"_encrypted" => a_kind_of(String)}]
    end
  end

  it "refuses to be negated, since a misspelled name would pass" do
    expect { expect(job_class { def perform(user_id, token:) = nil }).not_to encrypt_arguments(:user_id) }
      .to raise_error(NotImplementedError, "encrypt_arguments doesn't support negation")
  end

  it "refuses to check no names, which every job would pass" do
    expect { encrypt_arguments }.to raise_error(ArgumentError, "encrypt_arguments needs the name of at least one argument")
  end
end
