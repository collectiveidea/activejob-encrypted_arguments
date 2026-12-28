# frozen_string_literal: true

require "rake"
require "securerandom"
require "support/good_job_app"

RSpec.describe ActiveJob::EncryptedArguments::GoodJobExtension do
  let(:old_key) { SecureRandom.bytes(32) }
  let(:new_key) { SecureRandom.bytes(32) }
  let(:token) { "tok_#{SecureRandom.hex(12)}" }

  let(:performed) { [] }
  let(:job_class) do
    performed = self.performed
    Class.new(ActiveJob::Base) do
      include ActiveJob::EncryptedArguments

      retry_on IOError, wait: 1.hour

      define_method(:perform) do |name, token:, failures: 0|
        raise IOError, "not yet" if executions <= failures

        performed << [name, token]
      end
    end
  end

  # @param key [String] the current key
  def use_keys(key, **options)
    ActiveJob::EncryptedArguments.encryptor = ActiveJob::EncryptedArguments.encryptor_for(key, **options)
  end

  # @param active_job [ActiveJob::Base]
  # @return [GoodJob::Job] its row
  def job_row(active_job) = GoodJob::Job.find(active_job.job_id)

  # @param active_job [ActiveJob::Base]
  # @return [GoodJob::Execution] the row of its only run
  def execution_row(active_job) = GoodJob::Execution.where(active_job_id: active_job.job_id).sole

  # @param row [GoodJob::Job, GoodJob::Execution]
  # @param key [String]
  # @return [Boolean] whether that key alone decrypts the row's last argument
  def under?(row, key)
    ActiveJob::EncryptedArguments.encryptor_for(key).decrypt_and_verify(row.serialized_params["arguments"].last.fetch("_encrypted"))
    true
  rescue ActiveSupport::MessageEncryptor::InvalidMessage
    false
  end

  # @return [ActiveJob::EncryptedArguments::GoodJobExtension::Reencryption::Outcome]
  def outcome(job_count: 0, execution_count: 0, unreadable_queued_count: 0, unreadable_kept_count: 0)
    ActiveJob::EncryptedArguments::GoodJobExtension::Reencryption::Outcome.new(job_count:, execution_count:, unreadable_queued_count:, unreadable_kept_count:)
  end

  before do
    stub_const("SecretJob", job_class)
    use_keys(old_key)
  end

  around do |example|
    original = ActiveJob::EncryptedArguments.instance_variable_get(:@encryptor)
    example.run
  ensure
    ActiveJob::EncryptedArguments.encryptor = original
    [GoodJob::Job, GoodJob::Execution].each(&:delete_all)
  end

  # The module's constants are a job's own too, ahead of the top level's.
  it "leaves GoodJob's name alone in a job that includes the module" do
    expect(SecretJob.const_get(:GoodJob)).to be GoodJob
  end

  describe "the dashboard" do
    # @param path [String]
    # @return [String] the page's text
    def page(path)
      session = ActionDispatch::Integration::Session.new(GoodJobApp)
      session.get("/good_job/#{path}")
      expect(session.response).to have_attributes(status: 200)
      CGI.unescapeHTML(session.response.body)
    end

    # @param row [GoodJob::Job, GoodJob::Execution]
    # @return [String] what its last argument holds
    def message(row) = row.serialized_params["arguments"].last.fetch("_encrypted")

    it "shows a job's encrypted argument as encrypted, and the ones before it as given", :aggregate_failures do
      job = SecretJob.perform_later("unlock", token:)
      body = page("jobs/#{job.job_id}")

      expect(body).to match(/"arguments": \[\s*"unlock",\s*"\[ENCRYPTED\]"\s*\]/)
      expect(body).not_to include(message(job_row(job)))
      expect(body).not_to include(token)
    end

    it "shows an execution's the same way", :aggregate_failures do
      job = SecretJob.perform_later("unlock", token:)
      GoodJob.perform_inline
      execution = execution_row(job)
      body = page("jobs/#{job.job_id}/executions/#{execution.id}")

      expect(body).to match(/"arguments": \[\s*"unlock",\s*"\[ENCRYPTED\]"\s*\]/)
      expect(body).not_to include(message(execution))
    end

    it "shows one that no key decrypts" do
      job = SecretJob.perform_later("unlock", token:)
      use_keys(new_key)

      expect(page("jobs/#{job.job_id}")).to include("[ENCRYPTED]")
    end

    it "can discard a job that no key decrypts", :aggregate_failures do
      job = SecretJob.perform_later("unlock", token:)
      use_keys(new_key)
      session = ActionDispatch::Integration::Session.new(GoodJobApp)
      session.put("/good_job/jobs/#{job.job_id}/discard")

      expect(session.response).to have_attributes(status: 303)
      expect(job_row(job)).to be_discarded
    end

    it "leaves every argument filtered for a job that logs none" do
      job_class.log_arguments = false
      job = SecretJob.perform_later("unlock", token:)

      expect(job_row(job).display_arguments).to eq ["[FILTERED]", "[FILTERED]"]
    end

    it "shows the arguments of a job that doesn't encrypt them as GoodJob does" do
      stub_const("PlainJob", Class.new(ActiveJob::Base))

      expect(job_row(PlainJob.perform_later("unlock", 42)).display_arguments).to eq ["unlock", 42]
    end
  end

  describe described_class::Reencryption do
    context "when the key is rotated" do
      let!(:queued) { SecretJob.perform_later("queued", token:) }
      let!(:retried) { SecretJob.set(priority: -1).perform_later("retried", token:, failures: 1) }
      let!(:under_new_key) do
        GoodJob.perform_inline(limit: 1)
        use_keys(new_key, previous: [old_key])
        SecretJob.perform_later("new", token:)
      end

      it "moves the jobs and the executions under the old key onto the new one", :aggregate_failures do
        expect(execution_row(retried).error).to start_with("IOError")
        untouched = job_row(under_new_key).serialized_params

        expect(described_class.call).to eq outcome(job_count: 2, execution_count: 1)
        expect([job_row(queued), job_row(retried), execution_row(retried)]).to all(satisfy { |row| under?(row, new_key) })
        expect(job_row(under_new_key).serialized_params).to eq untouched
      end

      it "changes nothing but the last argument" do
        rows = [job_row(queued), job_row(retried), execution_row(retried)]
        described_class.call

        rows.each do |row|
          before = row.attributes
          after = row.reload.attributes
          [before, after].each { |attributes| attributes["serialized_params"]["arguments"].pop }
          expect(after).to eq before
        end
      end

      it "moves nothing on a second run" do
        described_class.call

        expect(described_class.call).to eq outcome
      end

      it "leaves every job able to run once the old key is removed" do
        described_class.call
        use_keys(new_key)
        job_row(retried).update!(scheduled_at: Time.current)
        GoodJob.perform_inline

        expect(performed).to contain_exactly(["queued", token], ["retried", token], ["new", token])
      end

      # A retry can store the job again between a run's read and its write.
      it "keeps a write that replaced a row since it was read", :aggregate_failures do
        row = job_row(queued)
        own_write = ["queued", {"_encrypted" => "the retry's own"}]
        allow(ActiveJob::EncryptedArguments).to receive(:reencrypt).and_wrap_original do |original, stored|
          original.call(stored).tap do
            row.update!(serialized_params: row.serialized_params.merge("arguments" => own_write)) if stored.first == "queued"
          end
        end

        expect(described_class.call).to eq outcome(job_count: 1, execution_count: 1)
        expect(row.reload.serialized_params["arguments"]).to eq own_write
      end
    end

    # Active Job stores again, on a retry, the arguments that a worker read.
    it "stays done when a worker that read a job before it then retries that job, whose arguments didn't load", :aggregate_failures do
      job = SecretJob.perform_later("unlock", token:)
      use_keys(new_key, previous: [old_key])
      job_class.retry_on ActiveJob::DeserializationError, wait: 1.hour
      runs = []
      allow(ActiveJob::Arguments).to receive(:deserialize) do
        2.times { runs << described_class.call }
        raise IOError, "the database stopped answering"
      rescue IOError
        raise ActiveJob::DeserializationError
      end
      GoodJob.perform_inline

      expect(runs).to eq [outcome(job_count: 1, execution_count: 1), outcome]
      expect(job_row(job).error).to start_with("ActiveJob::DeserializationError")
      expect(under?(job_row(job), new_key)).to be true
    end

    it "counts the queued jobs that no key decrypts apart from the kept rows, and leaves them all as stored", :aggregate_failures do
      SecretJob.perform_later("finished", token:)
      SecretJob.perform_later("retried", token:, failures: 1)
      GoodJob.perform_inline
      SecretJob.perform_later("queued", token:)
      use_keys(new_key)
      rows = [*GoodJob::Job.all, *GoodJob::Execution.all]
      stored = rows.map(&:serialized_params)

      expect(described_class.call).to eq outcome(unreadable_queued_count: 2, unreadable_kept_count: 3)
      expect(rows.map { |row| row.reload.serialized_params }).to eq stored
    end

    it "reads past jobs that don't encrypt their arguments" do
      stub_const("PlainJob", Class.new(ActiveJob::Base))
      PlainJob.perform_later
      PlainJob.perform_later("unlock", {"_encrypted" => "the job's own"})

      expect(described_class.call).to eq outcome
    end

    it "refuses to run while the encryptor is transitional, even with nothing stored" do
      use_keys(new_key, previous: [old_key], transitional: true)

      expect { described_class.call }.to raise_error(RuntimeError, /\Acan't re-encrypt while the encryptor is transitional/)
    end
  end

  describe "encrypted_arguments:good_job:reencrypt" do
    let(:task) { @task.tap(&:reenable) }
    let(:nothing_left) do
      "Nothing needs a previous key. If every process ran the second deploy of the rotation before this run started, you can remove the old key.\n"
    end

    # Load the tasks only once, because Ruby resets a file's line counts each
    # time the file loads.
    before(:all) do
      rake = Rake.with_application { GoodJobApp.load_tasks }
      @task = rake["encrypted_arguments:good_job:reencrypt"]
    end

    # @param counts [Hash{Symbol => Integer}]
    def stub_outcome(**counts)
      allow(described_class::Reencryption).to receive(:call).and_return(outcome(**counts))
    end

    it "loads the app first, whose initializer sets the encryptor" do
      expect(task.prerequisites).to eq ["environment"]
    end

    it "moves the stored jobs, and says what it moved" do
      job = SecretJob.perform_later("unlock", token:)
      use_keys(new_key, previous: [old_key])

      expect { task.invoke }.to output("Re-encrypted 1 job and 0 executions under the current key.\n").to_stdout
      expect(under?(job_row(job), new_key)).to be true
    end

    it "says when the old key can go once it finds nothing to move" do
      expect { task.invoke }.to output("Re-encrypted 0 jobs and 0 executions under the current key.\n#{nothing_left}").to_stdout
    end

    it "doesn't say so when it moved an execution" do
      stub_outcome(execution_count: 1)

      expect { task.invoke }.to output("Re-encrypted 0 jobs and 1 execution under the current key.\n").to_stdout
    end

    # No key held decrypts them, so removing one changes nothing for them.
    it "reports kept rows that no key decrypts, and still says when the old key can go" do
      stub_outcome(unreadable_kept_count: 3)

      expect { task.invoke }.to output("Re-encrypted 0 jobs and 0 executions under the current key.\n" \
        "No key decrypts 3 kept rows: finished or discarded jobs, and executions. " \
        "To retry a discarded job, first add the key that encrypted it as a previous key.\n" \
        "#{nothing_left}").to_stdout
    end

    {1 => ["1 queued job", "1 kept row", "it"], 2 => ["2 queued jobs", "2 kept rows", "them"]}.each do |count, (jobs, rows, them)|
      it "exits 1 for #{jobs} that no key decrypts, without saying that the old key can go" do
        stub_outcome(unreadable_queued_count: count, unreadable_kept_count: count)

        expect { expect { task.invoke }.to raise_error(SystemExit) { |exit| expect(exit.status).to eq 1 } }
          .to output("Re-encrypted 0 jobs and 0 executions under the current key.\n" \
            "No key decrypts #{rows}: finished or discarded jobs, and executions. " \
            "To retry a discarded job, first add the key that encrypted it as a previous key.\n").to_stdout
          .and output("No key decrypts #{jobs}, which will fail to run. Add the key that encrypted #{them} as a previous key, " \
            "deploy, and run this again. If you no longer have the key, discard #{them}.\n").to_stderr
      end
    end

    # The app's error tracker hears of a failed run through it.
    it "lets an error out, such as the refusal to run while the encryptor is transitional" do
      use_keys(new_key, previous: [old_key], transitional: true)

      expect { task.invoke }.to raise_error(RuntimeError, /transitional/)
    end
  end
end
