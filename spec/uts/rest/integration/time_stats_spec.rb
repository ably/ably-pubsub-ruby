# frozen_string_literal: true

# Derived from uts/rest/integration/time_stats.md in ably/specification.
#
# Spec points: RSC16, RSC6

require 'uts/uts_helper'

RSpec.describe 'UTS rest/integration/time_stats' do
  # UTS: rest/integration/RSC16/time-returns-server-time-0
  it 'RSC16 - time() returns server time' do
    client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: false)

    before_request = Time.now
    server_time = client.time
    after_request = Time.now

    expect(server_time).to be_a(Time)
    expect(server_time).to be >= before_request - 5
    expect(server_time).to be <= after_request + 5
  end

  # UTS: rest/integration/RSC6/stats-returns-result-0
  it 'RSC6 - stats() returns application statistics' do
    client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: false)

    result = client.stats

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items).to be_a(Array)

    if result.items.length > 0
      expect(result.items[0].interval_id).to be_a(String)
      expect(%w[minute hour day month]).to include(result.items[0].unit.to_s)
    end
  end

  # UTS: rest/integration/RSC6/stats-with-parameters-1
  it 'RSC6 - stats() with parameters' do
    client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: false)

    result = client.stats(limit: 5, direction: 'forwards', unit: 'hour')

    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to be <= 5
  end
end
