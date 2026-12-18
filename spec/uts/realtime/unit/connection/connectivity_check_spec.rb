# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/connectivity_check_test.md in ably/specification.
#
# Spec points: REC3, REC3a, REC3b

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/connectivity_check' do
  # NOTE: the specification's checkConnectivity() is connection.internet_up? here, the name
  # 2.x already gives the check. It blocks and returns true or false.

  # The specification installs only a mock HTTP client, but its clients auto-connect. This
  # mock WebSocket keeps that connection off the network and lets it connect and close
  # cleanly; nothing in the tests depends on it.
  def connecting_mock_ws
    UTS::MockWebSocket.new(on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) })
  end

  # UTS: realtime/unit/REC3a/default-connectivity-check-url-0
  it 'REC3a - Default connectivity check URL' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.to_s == 'https://internet-up.ably-realtime.com/is-the-internet-up.txt'
          req.respond_with(200, 'yes')
        else
          req.respond_with(404, { 'error' => { 'code' => 40_400 } })
        end
      end
    )

    client = realtime_client(connecting_mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret')

    # Trigger connectivity check (implementation-specific)
    # Some libraries expose this, others do it internally
    _result = client.connection.internet_up?

    connectivity_requests = captured_requests.select { |r| r.url.path.include?('is-the-internet-up') }
    expect(connectivity_requests.length).to be >= 1
    expect(connectivity_requests[0].url.to_s).to eq('https://internet-up.ably-realtime.com/is-the-internet-up.txt')

    close_client(client)
  end

  # UTS: realtime/unit/REC3b/custom-connectivity-check-url-0
  it 'REC3b - Custom connectivity check URL' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.to_s == 'https://custom.example.com/connectivity'
          req.respond_with(200, 'ok')
        else
          req.respond_with(404, { 'error' => { 'code' => 40_400 } })
        end
      end
    )

    client = realtime_client(
      connecting_mock_ws,
      mock_http: mock_http,
      key: 'appId.keyId:keySecret',
      connectivity_check_url: 'https://custom.example.com/connectivity'
    )

    _result = client.connection.internet_up?

    connectivity_requests = captured_requests.select { |r| r.url.host == 'custom.example.com' }
    expect(connectivity_requests.length).to be >= 1
    expect(connectivity_requests[0].url.to_s).to eq('https://custom.example.com/connectivity')

    # Should NOT request the default URL
    default_requests = captured_requests.select { |r| r.url.host == 'internet-up.ably-realtime.com' }
    expect(default_requests.length).to eq(0)

    close_client(client)
  end

  # UTS: realtime/unit/REC3/connectivity-check-validation-0
  it 'REC3 - Connectivity check response validation' do
    # NOTE: the specification's table lists five cases, but gives setups only for cases 1, 2
    # and 4. Cases 3 (HTTP 200 with an empty body) and 5 (network error) have none, so they
    # aren't tested here.

    # Case 1 - Success
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        if req.url.to_s == 'https://internet-up.ably-realtime.com/is-the-internet-up.txt'
          req.respond_with(200, 'yes')
        else
          req.respond_with(404, { 'error' => { 'code' => 40_400 } })
        end
      end
    )

    client = realtime_client(connecting_mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret')
    result = client.connection.internet_up?

    expect(result).to be(true)

    close_client(client)

    # Case 2 - Wrong body
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        if req.url.to_s == 'https://internet-up.ably-realtime.com/is-the-internet-up.txt'
          req.respond_with(200, 'no')
        else
          req.respond_with(404, { 'error' => { 'code' => 40_400 } })
        end
      end
    )

    client = realtime_client(connecting_mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret')
    result = client.connection.internet_up?

    expect(result).to be(false)

    close_client(client)

    # Case 4 - HTTP error
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        if req.url.to_s == 'https://internet-up.ably-realtime.com/is-the-internet-up.txt'
          req.respond_with(404, 'Not Found')
        else
          req.respond_with(404, { 'error' => { 'code' => 40_400 } })
        end
      end
    )

    client = realtime_client(connecting_mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret')
    result = client.connection.internet_up?

    expect(result).to be(false)

    close_client(client)
  end
end
