# frozen_string_literal: true

require "rspec/expectations"
require "activejob/encrypted_arguments"

# Checks that a job encrypts the arguments you name, in every call that its
# `perform` accepts:
#
#   it { expect(SendResetLinkJob).to encrypt_arguments(:token, :pin) }
#
# It reads the signature of `perform` and does not run the job, so it needs no
# encryptor. You can't negate it, because a misspelled name would then pass.
#
# @param names [Array<Symbol>] the names of the arguments, as `perform` has them
# @raise [ArgumentError] when given no names
RSpec::Matchers.define :encrypt_arguments do |*names|
  raise ArgumentError, "encrypt_arguments needs the name of at least one argument" if names.empty?

  match do |job|
    job_class = job.is_a?(Class) ? job : job.class
    @problems = problems_with(job_class, names)
    @problems.empty?
  end

  match_when_negated { raise NotImplementedError, "encrypt_arguments doesn't support negation" }

  failure_message { "#{super()}, but #{@problems.join(", and ")}" }

  # @param job_class [Class]
  # @param names [Array<Symbol>]
  # @return [Array<String>] why the job doesn't encrypt them all, empty when it does
  def problems_with(job_class, names)
    return ["it doesn't include ActiveJob::EncryptedArguments"] unless job_class.include?(ActiveJob::EncryptedArguments)

    parameters = job_class.instance_method(:perform).parameters
    (names - always_encrypted(parameters)).map do |name|
      if parameters.any? { |_type, parameter| parameter == name }
        "the queue can store #{name.inspect} in plain text, because only the last argument is encrypted: take it as a keyword argument"
      else
        "perform has no argument #{name.inspect}"
      end
    end
  end

  # @param parameters [Array<Array<Symbol>>] as `Method#parameters` gives them
  # @return [Array<Symbol>] the names whose whole value is in the last argument
  #   of every call that passes them
  def always_encrypted(parameters)
    keywords = parameters.filter_map { |type, name| name if %i[keyreq key keyrest].include?(type) }
    return keywords if keywords.any?

    last_type, last_name = parameters.reverse.find { |type, _name| %i[req opt rest].include?(type) }
    (last_type == :rest) ? [] : [last_name]
  end
end
