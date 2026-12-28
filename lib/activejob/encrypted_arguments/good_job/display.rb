# frozen_string_literal: true

module ActiveJob
  module EncryptedArguments
    module GoodJobExtension
      # Shows an encrypted last argument as {PLACEHOLDER} on GoodJob's
      # dashboard, for a job and for each of its executions. Nothing is
      # decrypted, so a row that no key decrypts still renders.
      module Display
        PLACEHOLDER = "[ENCRYPTED]"

        # @return [Array] the arguments as GoodJob shows them, an encrypted
        #   last one as {PLACEHOLDER} unless GoodJob filtered it out itself
        def display_arguments
          displayed = super
          return displayed unless EncryptedArguments.encrypted?(displayed)

          [*displayed[...-1], PLACEHOLDER]
        end
      end
    end
  end
end
