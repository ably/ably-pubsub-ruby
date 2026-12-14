# frozen_string_literal: true

# Derived from uts/rest/unit/time.md in ably/specification.
#
# Spec points: RSC16

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/time' do
  # UTS: rest/unit/RSC16/returns-server-time-0
  it 'RSC16 - time() returns server time' do
    captured_requests = []
    server_time_ms = 1704067200000 # 2024-01-01 00:00:00 UTC

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [server_time_ms])
      end
    )
    client = rest_client(mock_http, key: 'app.key:secret')

    result = client.time

    expect(result).to be_a(Time)
    expect((result.to_f * 1000).round).to eq(server_time_ms)

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.method).to eq('GET')
    expect(request.path).to eq('/time')
  end

  # UTS: rest/unit/RSC16/request-format-get-time-1
  it 'RSC16 - time() request format' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1704067200000])
      end
    )
    client = rest_client(mock_http, key: 'app.key:secret')

    client.time

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]

    expect(request.method).to eq('GET')
    expect(request.path).to eq('/time')

    expect(request.headers).to include('X-Ably-Version')
    expect(request.headers).to include('Ably-Agent')
  end

  # UTS: rest/unit/RSC16/no-auth-required-2
  it 'RSC16 - time() does not require authentication' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1704067200000])
      end
    )
    client = rest_client(mock_http, key: 'app.key:secret')

    result = client.time

    expect(result).to be_a(Time)

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.headers).not_to include('Authorization')
  end

  # UTS: rest/unit/RSC16/works-without-tls-3
  it 'RSC16 - time() works without TLS' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1704067200000])
      end
    )
    client = rest_client(mock_http, key: 'app.key:secret', tls: false, use_token_auth: true)

    result = client.time

    expect(result).to be_a(Time)

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.url.scheme).to eq('http')

    expect(request.headers).not_to include('Authorization')
  end

  # UTS: rest/unit/RSC16/error-propagated-4
  it 'RSC16 - time() error handling' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(500, {
          'error' => {
            'message' => 'Internal server error',
            'code' => 50000,
            'statusCode' => 500
          }
        })
      end
    )
    client = rest_client(mock_http, key: 'app.key:secret')

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.status).to eq(500)
      expect(error.code).to eq(50000)
    }
  end
end
