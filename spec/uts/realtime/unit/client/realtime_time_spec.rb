# frozen_string_literal: true

# Derived from uts/realtime/unit/client/realtime_time.md in ably/specification.
#
# Spec points: RTC6, RTC6a

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/client/realtime_time' do
  # UTS: realtime/unit/RTC6/time-proxies-rest-0
  it 'RTC6 - RealtimeClient#time proxies to RestClient#time' do
    # NOTE: the specification has no pseudocode of its own: it says the tests in
    # uts/rest/unit/time.md (RSC16) should be run against a RealtimeClient in place of a
    # RestClient. With one test for its one Test ID, this runs the first of them,
    # rest/unit/RSC16/returns-server-time-0, on a realtime client; the rest stay in
    # spec/uts/rest/unit/time_spec.rb. The client doesn't connect (autoConnect: false),
    # as a RestClient wouldn't, so its mock WebSocket is never used.
    captured_requests = []
    server_time_ms = 1704067200000 # 2024-01-01 00:00:00 UTC

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [server_time_ms])
      end
    )
    client = realtime_client(mock_ws, mock_http: mock_http, key: 'app.key:secret', auto_connect: false)

    result = client.time

    # Result should be a DateTime matching the server timestamp
    expect(result).to be_a(Time)
    expect(as_ms(result)).to eq(server_time_ms)

    # Verify correct endpoint was called
    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.path).to eq('/time')
    close_client(client)
  end
end
