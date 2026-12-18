# frozen_string_literal: true

# Derived from uts/rest/unit/rest_client.md in ably/specification. The three RSC18 tests are
# derived at 7e368041 (ably/specification#619); the rest at 33505500, as the README says.
#
# Spec points: RSC5, RSC7, RSC7c, RSC7d, RSC7e, RSC8, RSC8a, RSC8b, RSC8c, RSC8d, RSC8e,
# RSC13, RSC17, RSC18
#
# httpRequestTimeout is milliseconds in the specification and seconds in ably-ruby
# (http_request_timeout).

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/rest_client' do
  # UTS: rest/unit/RSC5/auth-attribute-accessible-0
  it 'RSC5 - auth attribute' do
    mock_http = UTS::MockHttpClient.new(on_connection_attempt: ->(conn) { conn.respond_with_success })
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    expect(client.auth).not_to be_nil
    expect(client.auth).to be_a(Ably::Auth)
  end

  # UTS: rest/unit/RSC7e/ably-version-header-0
  it 'RSC7e - X-Ably-Version header' do
    captured_request = nil

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_request = req
        req.respond_with(200, [1234567890000])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.time

    expect(captured_request).not_to be_nil
    expect(captured_request.headers).to include('X-Ably-Version')
    expect(captured_request.headers['X-Ably-Version']).to match(/[0-9.]+/)
  end

  # UTS: rest/unit/RSC7d/ably-agent-header-format-0
  it 'RSC7d - Ably-Agent header',
     spec_error: 'the Agent pattern rejects the hyphenated library name RSC7d1 allows' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1234567890000])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.time

    request = captured_requests[0]
    expect(request.headers).to include('Ably-Agent')

    agent = request.headers['Ably-Agent']
    expect(agent).to match(%r{ably-[a-z]+/[0-9]+\.[0-9]+\.[0-9]+})
  end

  # UTS: rest/unit/RSC7c/request-id-included-0
  it 'RSC7c - request ID when addRequestIds enabled' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1234567890000])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', add_request_ids: true)

    client.time

    request = captured_requests[0]
    expect(request.url.query_params).to include('request_id')

    request_id = request.url.query_params['request_id']
    expect(request_id.length).to be >= 12
    expect(request_id).to match(/[A-Za-z0-9_-]+/)
  end

  # UTS: rest/unit/RSC7c/request-id-preserved-fallback-1
  it 'RSC7c - request ID preserved on fallback retry' do
    request_count = 0
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        if request_count == 1
          req.respond_with(500, { 'error' => { 'message' => 'Internal error', 'code' => 50000, 'statusCode' => 500 } })
        else
          req.respond_with(200, [1234567890000])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret',
                                    add_request_ids: true,
                                    fallback_hosts: ['a.example.com', 'b.example.com'])

    client.time

    expect(captured_requests.length).to eq(2)

    request_id_1 = captured_requests[0].url.query_params['request_id']
    request_id_2 = captured_requests[1].url.query_params['request_id']

    expect(request_id_1).to eq(request_id_2)
  end

  # UTS: rest/unit/RSC8a/protocol-selection-0
  it 'RSC8a, RSC8b - protocol selection' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )

    test_cases = [
      { use_binary_protocol: true, expected_content_type: 'application/x-msgpack' },
      { use_binary_protocol: false, expected_content_type: 'application/json' }
    ]

    test_cases.each do |test_case|
      captured_requests.clear

      client = rest_client(mock_http, key: 'appId.keyId:keySecret',
                                      use_binary_protocol: test_case[:use_binary_protocol])

      client.channels.get('test').publish('e', 'd')

      request = captured_requests[0]
      expect(request.headers['Content-Type']).to eq(test_case[:expected_content_type])
      expect(request.headers['Accept']).to eq(test_case[:expected_content_type])
    end
  end

  # UTS: rest/unit/RSC8c/accept-content-type-headers-0
  it 'RSC8c - Accept and Content-Type headers' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'serials' => ['s1'] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    client.channels.get('test').publish('e', 'd')

    request = captured_requests[0]
    expect(request.headers['Accept']).to eq('application/json')
    expect(request.headers['Content-Type']).to eq('application/json')
  end

  # UTS: rest/unit/RSC8d/mismatched-response-content-type-0
  it 'RSC8d - handle mismatched response Content-Type' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        # Client requests JSON but server returns msgpack
        req.respond_with(200, MessagePack.pack([1234567890000]), { 'Content-Type' => 'application/x-msgpack' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    result = client.time

    expect(result).to be_a(Time)
  end

  # UTS: rest/unit/RSC8e/unsupported-content-type-0
  it 'RSC8e - unsupported Content-Type handling',
     deviation: 'an unsupported Content-Type on a 2xx raises with no statusCode or code, not 400/40013' do
    # Case 1: error status
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(500, '<html>Server Error</html>', { 'Content-Type' => 'text/html' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.status).to eq(500)
    }

    # Case 2: success status but bad content
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, '<html>OK</html>', { 'Content-Type' => 'text/html' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.status).to eq(400)
      expect(error.code).to eq(40013)
    }
  end

  # UTS: rest/unit/RSC8/error-decoded-from-msgpack-0
  it 'RSC8 - error response decoded from MessagePack' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(400,
                         MessagePack.pack({ 'error' => { 'code' => 40099, 'statusCode' => 400, 'message' => 'Test error' } }),
                         { 'Content-Type' => 'application/x-msgpack' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: true)

    expect { client.time }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40099)
      expect(error.status).to eq(400)
      # DEVIATION: see deviations.md. The library decorates the server's message with the
      # status and code, so it starts with the server's text rather than equalling it.
      # Spec: error.message == "Test error".
      expect(error.message).to start_with('Test error')
    }
  end

  # UTS: rest/unit/RSC13/request-timeout-enforced-0
  it 'RSC13 - request timeouts' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret',
                                    http_request_timeout: 1,
                                    fallback_hosts: [])

    time_future = in_background { client.time }

    request = mock_http.await_request
    request.respond_with_delay(5000, 200, [1234567890000])

    # DEVIATION: see deviations.md. A request timeout raises ConnectionTimeout with code
    # 80014 ("connection timed out") and a message saying "timed out". Spec: code 50003, or
    # a message containing "timeout".
    expect { time_future.value }.to raise_error(Ably::Exceptions::ConnectionTimeout) { |error|
      expect(error.code).to eq(80014)
      expect(error.message).to include('timed out')
    }
  end

  # UTS: rest/unit/RSC17/client-id-from-options-0
  it 'RSC17 - clientId attribute' do
    mock_http = UTS::MockHttpClient.new(on_connection_attempt: ->(conn) { conn.respond_with_success })
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', client_id: 'explicit-client-id')

    expect(client.client_id).to eq('explicit-client-id')
    expect(client.client_id).to eq(client.auth.client_id)
  end

  # UTS: rest/unit/RSC18/tls-controls-protocol-scheme-0
  it 'RSC18 - TLS configuration' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1234567890000])
      end
    )

    test_cases = [
      { tls: true, expected_scheme: 'https' },
      { tls: false, expected_scheme: 'http' }
    ]

    test_cases.each do |test_case|
      captured_requests.clear

      client = rest_client(mock_http, token: 'some-token-string', tls: test_case[:tls])

      client.time

      request = captured_requests[0]
      expect(request.url.scheme).to eq(test_case[:expected_scheme])
    end
  end

  # UTS: rest/unit/RSC18/basic-auth-over-http-rejected-1
  it 'RSC18 - Basic auth over HTTP rejected' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1234567890000])
      end
    )

    error = nil
    begin
      client = rest_client(mock_http, key: 'appId.keyId:keySecret', tls: false)
      # Attempt an authenticated request; the client may instead have failed at construction above.
      # NOTE: request() has no version parameter (see the header of request_spec.rb).
      client.request(:get, '/channels/test')
    rescue StandardError => e
      error = e
    end

    # An error must have surfaced by the time the request would have been sent.
    expect(error).not_to be_nil
    expect(error.message.include?('insecure') || error.message.include?('TLS')).to be(true)

    # No request carrying the key must have reached the transport over plaintext.
    expect(captured_requests.length).to eq(0)
  end

  # UTS: rest/unit/RSC18/token-auth-over-http-allowed-2
  it 'RSC18 - Token auth over HTTP allowed' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'channelId' => 'test' })
      end
    )

    client = rest_client(mock_http, token: 'some-token-string', tls: false)

    # NOTE: request() has no version parameter (see the header of request_spec.rb).
    response = client.request(:get, '/channels/test')

    expect(response.status_code).to eq(200)
    expect(captured_requests.length).to eq(1)
    expect(captured_requests[0].url.scheme).to eq('http')
    expect(captured_requests[0].headers['Authorization']).to start_with('Bearer ')
  end
end
