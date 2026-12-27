# frozen_string_literal: true

RSpec.describe ActiveJob::EncryptedArguments do
  it "has a version number" do
    expect(ActiveJob::EncryptedArguments::VERSION).not_to be nil
  end
end
