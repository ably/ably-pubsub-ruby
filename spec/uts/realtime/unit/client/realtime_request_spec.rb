# frozen_string_literal: true

# Derived from uts/realtime/unit/client/realtime_request.md in ably/specification.
#
# Spec points: RTC9
#
# As in rest/unit/request, the specification's request(method, path, version:, ...) is
# ably-ruby's request(method, path, params, body, headers), with the method as a lowercase
# Symbol and no version argument.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/client/realtime_request' do
  # UTS: realtime/unit/RTC9/request-proxies-rest-0
  it 'RTC9 - RealtimeClient#request proxies to RestClient#request' do
    # NOTE: the specification has no pseudocode of its own: it says the tests in
    # uts/rest/unit/request.md (RSC19) should be run against a RealtimeClient in place of
    # a RestClient. With one test for its one Test ID, this runs the first of them,
    # rest/unit/RSC19f/supports-http-methods-0, on a realtime client; the rest stay in
    # spec/uts/rest/unit/request_spec.rb. The clients don't connect (autoConnect: false),
    # as a RestClient wouldn't, so the mock WebSocket is never used.
    captured_requests = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) }
    )
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )

    test_cases = [
      { method: :get, expected_method: 'GET', path: '/test' },
      { method: :post, expected_method: 'POST', path: '/test' },
      { method: :put, expected_method: 'PUT', path: '/test' },
      { method: :patch, expected_method: 'PATCH', path: '/test' },
      { method: :delete, expected_method: 'DELETE', path: '/test' }
    ]

    test_cases.each do |test_case|
      captured_requests.clear

      client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)

      client.request(test_case[:method], test_case[:path])

      expect(captured_requests.length).to eq(1)
      request = captured_requests[0]
      expect(request.method).to eq(test_case[:expected_method])
      expect(request.url.path).to eq(test_case[:path])
      close_client(client)
    end
  end
end
