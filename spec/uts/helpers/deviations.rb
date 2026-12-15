# frozen_string_literal: true

module UTS
  # The gates writing-derived-tests.md asks for, as RSpec metadata.
  #
  #   it 'RSA7b - clientId from TokenDetails', deviation: 'auth.client_id ignores the token' do
  #
  # A test tagged +deviation:+ holds the spec-correct assertion for behaviour the SDK gets
  # wrong; one tagged +spec_error:+ is derived from a specification that is itself wrong.
  # Both are skipped unless RUN_DEVIATIONS is set, and both name an entry in
  # spec/uts/deviations.md. With RUN_DEVIATIONS set every gated test is expected to fail;
  # one that passes no longer records a deviation and its gate should come off.
  module Deviations
    def self.run?
      !ENV['RUN_DEVIATIONS'].to_s.empty?
    end

    def self.configure(config)
      config.before(:example, :deviation) do |example|
        skip "DEVIATION: #{example.metadata[:deviation]} (see spec/uts/deviations.md)" unless Deviations.run?
      end

      config.before(:example, :spec_error) do |example|
        skip "UTS SPEC ERROR: #{example.metadata[:spec_error]} (see spec/uts/deviations.md)" unless Deviations.run?
      end

      # A test that doesn't apply to ably-ruby at all, such as one for an optional feature
      # the library deliberately omits. It is always skipped, RUN_DEVIATIONS or not.
      config.before(:example, :not_applicable) do |example|
        skip "NOT APPLICABLE: #{example.metadata[:not_applicable]}"
      end
    end
  end
end
