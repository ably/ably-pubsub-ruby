# frozen_string_literal: true

# Derived from uts/realtime/unit/client/realtime_stats.md in ably/specification.
#
# Spec points: RTC5, RTC5a, RTC5b

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/client/realtime_stats' do
  # UTS: realtime/unit/RTC5/stats-proxies-rest-0
  it 'RTC5 - RealtimeClient#stats proxies to RestClient#stats' do
    # NOTE: the specification has no pseudocode of its own: it says the tests in
    # uts/rest/unit/stats.md (RSC6) should be run against a RealtimeClient in place of a
    # RestClient. With one test for its one Test ID, this runs the first of them,
    # rest/unit/RSC6a/returns-paginated-stats-0, on a realtime client; the rest stay in
    # spec/uts/rest/unit/stats_spec.rb. The client doesn't connect (autoConnect: false),
    # as a RestClient wouldn't, so its mock WebSocket is never used.
    captured_requests = []
    stats_data = [
      {
        'intervalId' => '2024-01-01:00:00',
        'unit' => 'hour',
        'all' => {
          'messages' => { 'count' => 100, 'data' => 5000 },
          'all' => { 'count' => 100, 'data' => 5000 }
        }
      },
      {
        'intervalId' => '2024-01-01:01:00',
        'unit' => 'hour',
        'all' => {
          'messages' => { 'count' => 150, 'data' => 7500 },
          'all' => { 'count' => 150, 'data' => 7500 }
        }
      }
    ]

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, stats_data)
      end
    )
    client = realtime_client(mock_ws, mock_http: mock_http, key: 'app.key:secret', auto_connect: false)

    result = client.stats

    # Result should be a PaginatedResult
    expect(result).to be_a(Ably::Models::PaginatedResult)
    expect(result.items.length).to eq(2)

    # Stats objects should have correct fields
    expect(result.items[0].interval_id).to eq('2024-01-01:00:00')
    expect(result.items[0].unit).to eq('hour')
    expect(result.items[1].interval_id).to eq('2024-01-01:01:00')

    # Verify correct endpoint and method
    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.path).to eq('/stats')
    close_client(client)
  end
end
