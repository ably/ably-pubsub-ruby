# frozen_string_literal: true

# Loaded by every test derived from the Universal Test Specifications (spec/uts). It is
# independent of spec/spec_helper.rb: none of the derived tests needs WebMock or the
# legacy support files, and none should come to depend on them.

require 'ably'
require 'ably/pubsub/server'

require 'uts/helpers/mock_http'
require 'uts/helpers/client'
require 'uts/helpers/values'
require 'uts/helpers/fake_clock'
require 'uts/helpers/deviations'
require 'uts/helpers/sandbox'
require 'uts/helpers/realtime'
require 'uts/helpers/proxy'
require 'uts/helpers/mock_vcdiff'

RSpec.configure do |config|
  config.include UTS::Helpers, file_path: %r{spec/uts/}
  config.extend UTS::GroupHelpers, file_path: %r{spec/uts/}
  UTS::Deviations.configure(config)
  UTS::Realtime.configure(config)
  UTS::Proxy.configure(config)

  config.after(:example, file_path: %r{spec/uts/}) do
    # A background request left waiting on the mock would otherwise outlive the test.
    uts_background_threads.each(&:kill)
  end

  config.after(:suite) do
    UTS::Sandbox.delete if UTS::Sandbox.created?
  end
end
