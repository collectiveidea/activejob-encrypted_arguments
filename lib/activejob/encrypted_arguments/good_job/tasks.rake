# frozen_string_literal: true

namespace :encrypted_arguments do
  namespace :good_job do
    desc "Move every stored job whose arguments a previous key encrypted onto the current key. " \
      "Run it when every process runs the second deploy of a key rotation, until it finds nothing to move"
    task reencrypt: :environment do
      outcome = ActiveJob::EncryptedArguments::GoodJobExtension::Reencryption.call
      queued = outcome.unreadable_queued_count
      kept = outcome.unreadable_kept_count

      puts "Re-encrypted #{outcome.job_count} #{"job".pluralize(outcome.job_count)} and " \
        "#{outcome.execution_count} #{"execution".pluralize(outcome.execution_count)} under the current key."
      if kept.positive?
        puts "No key decrypts #{kept} kept #{"row".pluralize(kept)}: finished or discarded jobs, and executions. " \
          "To retry a discarded job, first add the key that encrypted it as a previous key."
      end
      if queued.positive?
        them = (queued == 1) ? "it" : "them"
        abort "No key decrypts #{queued} queued #{"job".pluralize(queued)}, which will fail to run. " \
          "Add the key that encrypted #{them} as a previous key, deploy, and run this again. " \
          "If you no longer have the key, discard #{them}."
      end
      if outcome.job_count.zero? && outcome.execution_count.zero?
        puts "Nothing needs a previous key. If every process ran the second deploy of the rotation before this run " \
          "started, you can remove the old key."
      end
    end
  end
end
