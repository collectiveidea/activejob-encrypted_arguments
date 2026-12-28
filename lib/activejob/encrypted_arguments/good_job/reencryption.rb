# frozen_string_literal: true

module ActiveJob
  module EncryptedArguments
    module GoodJobExtension
      # Moves every stored job whose last argument a previous key encrypted onto
      # the current key. It reads both of GoodJob's tables, jobs and executions,
      # since both keep the arguments.
      #
      # A message doesn't say which key encrypted it, so a run decrypts every
      # encrypted row. A row no key decrypts is left as stored and counted.
      class Reencryption
        # What a run did.
        #
        # @!attribute [r] job_count
        #   @return [Integer] jobs moved onto the current key
        # @!attribute [r] execution_count
        #   @return [Integer] executions moved onto the current key
        # @!attribute [r] unreadable_queued_count
        #   @return [Integer] unfinished jobs no key decrypts, which will fail
        #     when they run
        # @!attribute [r] unreadable_kept_count
        #   @return [Integer] finished jobs, discarded ones included, and
        #     executions no key decrypts, which don't run unless somebody
        #     retries a discarded job
        Outcome = Data.define(:job_count, :execution_count, :unreadable_queued_count, :unreadable_kept_count)

        class << self
          # @return [Outcome]
          # @raise [RuntimeError] while the encryptor is transitional, before any
          #   row is read (see EncryptedArguments.ensure_current_key_encrypts!)
          def call
            EncryptedArguments.ensure_current_key_encrypts!

            queued = kept = 0
            job_count = reencrypt(::GoodJob::Job, :finished_at) { |job| job.finished_at ? kept += 1 : queued += 1 }
            execution_count = reencrypt(::GoodJob::Execution) { kept += 1 }

            Outcome.new(job_count:, execution_count:, unreadable_queued_count: queued, unreadable_kept_count: kept)
          end

          private

          # @param model [Class<GoodJob::Job>, Class<GoodJob::Execution>]
          # @param columns [Array<Symbol>] read beside the arguments
          # @yieldparam row [GoodJob::Job, GoodJob::Execution] one no key decrypts
          # @return [Integer] how many rows it moved
          def reencrypt(model, *columns)
            encrypted_rows(model).select(:id, :serialized_params, *columns).find_each.sum do |row|
              stored = row.serialized_params["arguments"]
              current = EncryptedArguments.reencrypt(stored)
              current ? write(model, row.id, stored.last, current.last) : 0
            rescue ActiveSupport::MessageEncryptor::InvalidMessage
              yield row
              0
            end
          end

          # @param model [Class<GoodJob::Job>, Class<GoodJob::Execution>]
          # @return [ActiveRecord::Relation] the rows whose last argument looks encrypted
          def encrypted_rows(model)
            model.where("serialized_params->'arguments'->-1->>? IS NOT NULL", ENVELOPE_KEY)
          end

          # Conditional on the row still holding what was read, so that a retry
          # that stored its arguments again meanwhile keeps its own write.
          #
          # @param model [Class<GoodJob::Job>, Class<GoodJob::Execution>]
          # @param id [String]
          # @param stored [Hash] the last argument as read
          # @param current [Hash] the same under the current key
          # @return [Integer] how many rows it wrote, 0 or 1
          def write(model, id, stored, current)
            model.where(id:).where("serialized_params->'arguments'->-1 = ?::jsonb", stored.to_json)
              .update_all(["serialized_params = jsonb_set(serialized_params, '{arguments,-1}', ?::jsonb)", current.to_json])
          end
        end
      end
    end
  end
end
