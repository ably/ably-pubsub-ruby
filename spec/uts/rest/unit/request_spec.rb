# frozen_string_literal: true

# Derived from uts/rest/unit/request.md in ably/specification.
#
# Spec points: RSC19, RSC19b, RSC19c, RSC19d, RSC19e, RSC19f, RSC19f1, HP1, HP3, HP4, HP5,
# HP6, HP7, HP8
#
# The specification's request(method, path, version:, params:, body:, headers:) is
# ably-ruby's request(method, path, params, body, headers), with the method as a
# lowercase Symbol. ably-ruby's request() takes no version argument (RSC19f1, gated
# below), so the other tests leave out the specification's `version: 3`.
#
# httpRequestTimeout is milliseconds in the specification and seconds in ably-ruby
# (http_request_timeout).

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/request' do
  # UTS: rest/unit/RSC19f/supports-http-methods-0
  it 'RSC19f - method signature supports required HTTP methods' do
    captured_requests = []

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

      client = rest_client(mock_http, key: 'appId.keyId:keySecret')

      client.request(test_case[:method], test_case[:path])

      expect(captured_requests.length).to eq(1)
      request = captured_requests[0]
      expect(request.method).to eq(test_case[:expected_method])
      expect(request.url.path).to eq(test_case[:path])
    end
  end

  # UTS: rest/unit/RSC19f/query-params-passed-1
  it 'RSC19f - query parameters passed correctly' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.request(:get, '/channels/test/messages', { 'limit' => '10', 'direction' => 'backwards' })

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.url.query_params['limit']).to eq('10')
    expect(request.url.query_params['direction']).to eq('backwards')
  end

  # UTS: rest/unit/RSC19f/custom-headers-passed-2
  it 'RSC19f - custom headers passed correctly' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.request(:get, '/test', {}, nil, { 'X-Custom-Header' => 'custom-value', 'X-Another' => 'another-value' })

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.headers['X-Custom-Header']).to eq('custom-value')
    expect(request.headers['X-Another']).to eq('another-value')
  end

  # UTS: rest/unit/RSC19f/request-body-sent-3
  it 'RSC19f - request body sent correctly' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'id' => '123' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    client.request(:post, '/channels/test/messages', {}, { 'name' => 'event', 'data' => 'payload' })

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    body = JSON.parse(request.body)
    expect(body['name']).to eq('event')
    expect(body['data']).to eq('payload')
  end

  # UTS: rest/unit/RSC19f1/version-param-sets-header-0
  it 'RSC19f1 - X-Ably-Version header uses explicit version parameter',
     deviation: 'request() has no version parameter and always sends the library protocol version' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    test_cases = [
      { version: 2, expected_header: '2' },
      { version: 3, expected_header: '3' }
    ]

    test_cases.each do |test_case|
      captured_requests.clear

      client.request(:get, '/test', {}, nil, {}, version: test_case[:version])

      request = captured_requests[0]
      expect(request.headers['X-Ably-Version']).to eq(test_case[:expected_header])
    end
  end

  # UTS: rest/unit/RSC19b/uses-configured-auth-0
  it 'RSC19b - uses configured authentication' do
    # Test case 1: Basic authentication (API key)
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.request(:get, '/test')

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.headers).to include('Authorization')
    expect(request.headers['Authorization']).to start_with('Basic ')

    credentials = Base64.decode64(request.headers['Authorization'][6..])
    expect(credentials).to eq('appId.keyId:keySecret')

    # Test case 2: Token authentication
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, token: 'my-token-string')

    client.request(:get, '/test')

    expect(captured_requests.length).to eq(1)
    request = captured_requests[0]
    expect(request.headers).to include('Authorization')
    expect(request.headers['Authorization']).to start_with('Bearer ')
  end

  # UTS: rest/unit/RSC19c/protocol-headers-json-0
  it 'RSC19c - protocol headers set correctly (JSON)' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    client.request(:post, '/test', {}, { 'data' => 'test' })

    request = captured_requests[0]
    expect(request.headers['Accept']).to eq('application/json')
    expect(request.headers['Content-Type']).to eq('application/json')
  end

  # UTS: rest/unit/RSC19c/protocol-headers-msgpack-1
  it 'RSC19c - protocol headers set correctly (MsgPack)' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        # msgpack_encode([]): the mock sends a String body as text/plain unless told otherwise
        req.respond_with(200, MessagePack.pack([]), { 'Content-Type' => 'application/x-msgpack' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: true)

    client.request(:post, '/test', {}, { 'data' => 'test' })

    request = captured_requests[0]
    expect(request.headers['Accept']).to eq('application/x-msgpack')
    expect(request.headers['Content-Type']).to eq('application/x-msgpack')
  end

  # UTS: rest/unit/RSC19c/body-encoded-per-protocol-2
  it 'RSC19c - request body encoded according to protocol' do
    # Test case 1: JSON encoding
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)

    client.request(:post, '/test', {}, { 'name' => 'event', 'data' => { 'nested' => 'value' } })

    request = captured_requests[0]
    body = JSON.parse(request.body)
    expect(body['name']).to eq('event')
    expect(body['data']['nested']).to eq('value')

    # Test case 2: MsgPack encoding
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, MessagePack.pack([]), { 'Content-Type' => 'application/x-msgpack' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: true)

    client.request(:post, '/test', {}, { 'name' => 'event', 'data' => 'value' })

    request = captured_requests[0]
    body = MessagePack.unpack(request.body)
    expect(body['name']).to eq('event')
    expect(body['data']).to eq('value')
  end

  # UTS: rest/unit/RSC19c/response-decoded-by-content-type-3
  it 'RSC19c - response body decoded according to Content-Type' do
    # Test case 1: JSON response
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200,
                         JSON.generate([{ 'id' => '1', 'name' => 'item1' }, { 'id' => '2', 'name' => 'item2' }]),
                         { 'Content-Type' => 'application/json' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    response = client.request(:get, '/test')
    items = response.items

    expect(items.length).to eq(2)
    expect(items[0]['id']).to eq('1')
    expect(items[1]['name']).to eq('item2')

    # Test case 2: MsgPack response
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, MessagePack.pack([{ 'id' => '1' }]), { 'Content-Type' => 'application/x-msgpack' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    response = client.request(:get, '/test')
    items = response.items

    expect(items.length).to eq(1)
    expect(items[0]['id']).to eq('1')
  end

  # UTS: rest/unit/RSC19d/response-status-code-0
  it 'RSC19d, HP4 - HttpPaginatedResponse provides status code' do
    [200, 201, 400, 404, 500].each do |status_code|
      # A 500 is a qualifying error (RSC15l3) and triggers fallback retries; the handler
      # answers every attempt with the same status.
      mock_http = UTS::MockHttpClient.new(
        on_connection_attempt: ->(conn) { conn.respond_with_success },
        on_request: lambda do |req|
          if status_code >= 400
            req.respond_with(status_code,
                             { 'error' => { 'message' => 'Error', 'code' => status_code * 100, 'statusCode' => status_code } })
          else
            req.respond_with(status_code, [])
          end
        end
      )
      client = rest_client(mock_http, key: 'appId.keyId:keySecret')

      response = client.request(:get, '/test')

      expect(response.status_code).to eq(status_code)
    end
  end

  # UTS: rest/unit/RSC19d/response-success-indicator-1
  it 'RSC19d, HP5 - HttpPaginatedResponse provides success indicator' do
    test_cases = [
      { status_code: 200, expected_success: true },
      { status_code: 201, expected_success: true },
      { status_code: 204, expected_success: true },
      { status_code: 299, expected_success: true },
      { status_code: 300, expected_success: false },
      { status_code: 400, expected_success: false },
      { status_code: 500, expected_success: false }
    ]

    test_cases.each do |test_case|
      status_code = test_case[:status_code]
      mock_http = UTS::MockHttpClient.new(
        on_connection_attempt: ->(conn) { conn.respond_with_success },
        on_request: lambda do |req|
          if status_code >= 400
            req.respond_with(status_code,
                             { 'error' => { 'message' => 'Error', 'code' => status_code * 100, 'statusCode' => status_code } })
          else
            req.respond_with(status_code, [])
          end
        end
      )
      client = rest_client(mock_http, key: 'appId.keyId:keySecret')

      response = client.request(:get, '/test')

      expect(response.success?).to eq(test_case[:expected_success]), "status #{status_code}"
    end
  end

  # UTS: rest/unit/RSC19d/response-error-code-header-2
  it 'RSC19d, HP6 - HttpPaginatedResponse provides error code from header' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(401,
                         { 'error' => { 'message' => 'Unauthorized', 'code' => 40101, 'statusCode' => 401 } },
                         { 'X-Ably-Errorcode' => '40101' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    response = client.request(:get, '/test')

    expect(response.error_code).to eq(40101)
  end

  # UTS: rest/unit/RSC19d/response-error-message-header-3
  it 'RSC19d, HP7 - HttpPaginatedResponse provides error message from header',
     deviation: 'an error response loses its headers: errorMessage is the exception message, not X-Ably-Errormessage' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(401,
                         { 'error' => { 'message' => 'Unauthorized', 'code' => 40101, 'statusCode' => 401 } },
                         { 'X-Ably-Errorcode' => '40101', 'X-Ably-Errormessage' => 'Token expired' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    response = client.request(:get, '/test')

    expect(response.error_message).to eq('Token expired')
  end

  # UTS: rest/unit/RSC19d/response-headers-accessible-4
  it 'RSC19d, HP8 - HttpPaginatedResponse provides all response headers' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, [], {
          'Content-Type' => 'application/json',
          'X-Request-Id' => 'req-123',
          'X-Custom-Header' => 'custom-value'
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    response = client.request(:get, '/test')

    headers = response.headers
    expect(headers['Content-Type']).to eq('application/json')
    expect(headers['X-Request-Id']).to eq('req-123')
    expect(headers['X-Custom-Header']).to eq('custom-value')
  end

  # UTS: rest/unit/RSC19d/response-items-decoded-5
  it 'RSC19d, HP3 - HttpPaginatedResponse provides response items' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, [
          { 'id' => 'msg1', 'name' => 'event1', 'data' => 'data1' },
          { 'id' => 'msg2', 'name' => 'event2', 'data' => 'data2' }
        ])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    response = client.request(:get, '/channels/test/messages')
    items = response.items

    expect(items.length).to eq(2)
    expect(items[0]['id']).to eq('msg1')
    expect(items[1]['id']).to eq('msg2')
  end

  # UTS: rest/unit/RSC19d/pagination-with-link-headers-6
  it 'RSC19d, HP1 - HttpPaginatedResponse pagination support',
     deviation: 'next() raises ArgumentError for a Link URL that does not start with ./' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        if req.url.query_params['page'] == '2'
          req.respond_with(200, [{ 'id' => '3' }], {})
        else
          req.respond_with(200, [{ 'id' => '1' }, { 'id' => '2' }],
                           { 'Link' => '</channels/test/messages?page=2>; rel="next"' })
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    response = client.request(:get, '/channels/test/messages')

    items1 = response.items
    expect(items1.length).to eq(2)
    expect(response.has_next?).to be(true)

    response = response.next
    items2 = response.items
    expect(items2.length).to eq(1)
    expect(items2[0]['id']).to eq('3')
    expect(response.has_next?).to be(false)
  end

  # UTS: rest/unit/RSC19d/non-array-response-handling-7
  it 'RSC19d - non-array response handling' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, { 'channelId' => 'test', 'status' => { 'isActive' => true } })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    response = client.request(:get, '/channels/test')
    items = response.items

    expect(items.length).to eq(1)
    expect(items[0]['channelId']).to eq('test')
  end

  # UTS: rest/unit/RSC19e/network-error-propagated-0
  it 'RSC19e - network error handling' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_refused }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', fallback_hosts: [])

    expect { client.request(:get, '/test') }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code == 80000 || error.message.include?('network') || error.message.include?('connection')).to be(true),
        "code #{error.code}, message #{error.message}"
    }
  end

  # UTS: rest/unit/RSC19e/timeout-error-handling-1
  it 'RSC19e - timeout error handling' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with_delay(5000, 200, []) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret',
                                    http_request_timeout: 1,
                                    fallback_hosts: [])

    # DEVIATION: see deviations.md. A request timeout raises ConnectionTimeout with code
    # 80014 ("connection timed out") and a message saying "timed out". Spec: code 50003, or
    # a message containing "timeout".
    expect { client.request(:get, '/test') }.to raise_error(Ably::Exceptions::ConnectionTimeout) { |error|
      expect(error.code).to eq(80014)
      expect(error.message).to include('timed out')
    }
  end

  # UTS: rest/unit/RSC19e/http-error-no-fallback-2
  it 'RSC19e - HTTP error status does not trigger fallback' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(400,
                         { 'error' => { 'message' => 'Bad request', 'code' => 40000, 'statusCode' => 400 } },
                         { 'X-Ably-Errorcode' => '40000' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret',
                                    fallback_hosts: ['a.ably-realtime.com', 'b.ably-realtime.com'])

    response = client.request(:get, '/test')

    expect(response.status_code).to eq(400)
    expect(response.success?).to be(false)
    expect(response.error_code).to eq(40000)

    expect(captured_requests.length).to eq(1)
  end

  # UTS: rest/unit/RSC19e/fallback-on-server-error-3
  it 'RSC19e, RSC15 - fallback hosts tried on server errors' do
    request_count = 0
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        request_count += 1
        if request_count == 1
          req.respond_with(500, 'Internal Server Error', { 'Content-Type' => 'text/plain' })
        else
          req.respond_with(200, [{ 'id' => '1' }])
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', fallback_hosts: ['fallback.ably-realtime.com'])

    response = client.request(:get, '/test')

    expect(response.status_code).to eq(200)
    expect(response.success?).to be(true)

    expect(captured_requests.length).to eq(2)
    expect(captured_requests[1].url.host).to eq('fallback.ably-realtime.com')
  end

  # UTS: rest/unit/RSC19b/cannot-override-auth-1
  it 'RSC19b - cannot override authentication',
     deviation: "a caller's Authorization header replaces the configured authentication" do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.request(:get, '/test', {}, nil, { 'Authorization' => 'Bearer malicious-token' })

    request = captured_requests[0]
    expect(request.headers['Authorization']).to start_with('Basic ')
    expect(request.headers['Authorization']).not_to eq('Bearer malicious-token')
  end

  # UTS: rest/unit/RSC19f/path-leading-slash-handling-4
  it 'RSC19f - path with leading slash' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [])
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    test_cases = [
      { path: '/channels/test', expected_path: '/channels/test' },
      { path: 'channels/test', expected_path: '/channels/test' }
    ]

    test_cases.each do |test_case|
      captured_requests.clear

      client.request(:get, test_case[:path])

      request = captured_requests[0]
      expect(request.url.path).to eq(test_case[:expected_path])
    end
  end

  # UTS: rest/unit/RSC19d/empty-response-handling-8
  it 'RSC19d - empty response handling' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(204, nil, {}) }
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    response = client.request(:delete, '/channels/test/messages/123')

    expect(response.status_code).to eq(204)
    expect(response.success?).to be(true)
    items = response.items
    expect(items.nil? || items.empty?).to be(true)
  end
end
