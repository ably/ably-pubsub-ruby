# frozen_string_literal: true

# Derived from uts/rest/unit/auth/authorize.md in ably/specification.
#
# Spec points: RSA10, RSA10a, RSA10b, RSA10e, RSA10g, RSA10i, RSA10j, RSA10k, RSA16c

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/auth/authorize' do
  # UTS: rest/unit/RSA10a/authorize-default-params-0
  it 'RSA10a - authorize() with default tokenParams' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.path.match?(%r{/keys/.*/requestToken})
          req.respond_with(200, {
            'token' => 'obtained-token',
            'expires' => now_ms + 3_600_000,
            'keyName' => 'appId.keyId'
          })
        else
          req.respond_with(200, { 'channelId' => 'test', 'status' => { 'isActive' => true } })
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    token_details = client.auth.authorize

    expect(token_details).to be_a(Ably::Models::TokenDetails)
    expect(token_details.token).to eq('obtained-token')

    client.channels.get('test').status
    # DEVIATION: the token is Base64-encoded (see bearer).
    expect(captured_requests.last.headers['Authorization']).to eq(bearer('obtained-token'))
  end

  # UTS: rest/unit/RSA10b/authorize-explicit-params-0
  it 'RSA10b - authorize() with explicit tokenParams',
     deviation: 'a token with no clientId is rejected as incompatible with a ClientOptions clientId' do
    callback_params = []

    mock_auth_callback = lambda do |params|
      callback_params << params
      Ably::Models::TokenDetails.new(token: 'callback-token', expires: now_ms + 3_600_000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, { 'channelId' => 'test' }) }
    )
    client = rest_client(mock_http, auth_callback: mock_auth_callback, client_id: 'default-client')

    # DEVIATION: ably-ruby's TokenParams#ttl is in seconds, so the specification's
    # 7200000 ms is 7200 here.
    client.auth.authorize(client_id: 'override-client', ttl: 7200)

    params = callback_params[0]
    expect(params[:client_id]).to eq('override-client')
    expect(params[:ttl]).to eq(7200)
  end

  # UTS: rest/unit/RSA10g/authorize-saves-params-0
  it 'RSA10g - authorize() saves tokenParams for reuse' do
    callback_invocations = []

    mock_auth_callback = lambda do |params|
      callback_invocations << params
      Ably::Models::TokenDetails.new(token: "token-#{callback_invocations.length}", expires: now_ms + 3_600_000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, []) }
    )
    client = rest_client(mock_http, auth_callback: mock_auth_callback)

    # DEVIATION: ably-ruby's TokenParams#ttl is in seconds, so the specification's
    # 3600000 ms is 3600 here.
    client.auth.authorize(client_id: 'saved-client', ttl: 3600)

    client.auth.authorize

    expect(callback_invocations.length).to eq(2)

    expect(callback_invocations[1][:client_id]).to eq('saved-client')
    expect(callback_invocations[1][:ttl]).to eq(3600)
  end

  # UTS: rest/unit/RSA16c/authorize-updates-token-details-0
  it 'RSA16c - authorize() updates Auth.tokenDetails' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, {
          'token' => 'new-token',
          'expires' => now_ms + 3_600_000,
          'keyName' => 'appId.keyId',
          'clientId' => 'token-client'
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    expect(client.auth.current_token_details).to be_nil

    result = client.auth.authorize

    expect(client.auth.current_token_details).not_to be_nil
    expect(client.auth.current_token_details.token).to eq('new-token')
    expect(client.auth.current_token_details.client_id).to eq('token-client')
    expect(client.auth.current_token_details).to be(result)
  end

  # UTS: rest/unit/RSA10e/authorize-replaces-auth-options-0
  it 'RSA10e - authorize() obtains the token via authOptions' do
    original_callback_called = false
    new_callback_called = false

    original_callback = lambda do |_params|
      original_callback_called = true
      Ably::Models::TokenDetails.new(token: 'original', expires: now_ms + 3_600_000)
    end

    new_callback = lambda do |_params|
      new_callback_called = true
      Ably::Models::TokenDetails.new(token: 'new', expires: now_ms + 3_600_000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, { 'channelId' => 'test' }) }
    )
    client = rest_client(mock_http, auth_callback: original_callback)

    client.auth.authorize(nil, auth_callback: new_callback)

    expect(original_callback_called).to be(false)
    expect(new_callback_called).to be(true)
  end

  # UTS: rest/unit/RSA10j/authorize-supersedes-authoptions-key-0
  it 'RSA10j - authorize() authOptions argument supersedes stored key',
     spec_error: 'the authUrl is answered with {"channelId": "test"}, so the first authorize() cannot succeed' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.path.match?(%r{/keys/.*/requestToken})
          req.respond_with(200, {
            'token' => 'token-via-key',
            'expires' => now_ms + 3_600_000,
            'keyName' => 'appId.keyId'
          })
        else
          req.respond_with(200, { 'channelId' => 'test' })
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    client.auth.authorize(nil, auth_url: 'https://new-auth.example.com/token')

    expect { client.auth.authorize(nil, {}) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40101)
      expect(error.status).to eq(401)
    }
  end

  # UTS: rest/unit/RSA10a/authorize-replaces-existing-token-1
  it 'RSA10a - authorize() when already authorized' do
    token_count = 0

    mock_auth_callback = lambda do |_params|
      token_count += 1
      Ably::Models::TokenDetails.new(token: "token-#{token_count}", expires: now_ms + 3_600_000)
    end

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, { 'channelId' => 'test' }) }
    )
    client = rest_client(mock_http, auth_callback: mock_auth_callback)

    result1 = client.auth.authorize
    result2 = client.auth.authorize

    expect(result1.token).to eq('token-1')
    expect(result2.token).to eq('token-2')
    expect(client.auth.current_token_details.token).to eq('token-2')
  end

  # UTS: rest/unit/RSA10k/authorize-query-time-0
  it 'RSA10k - authorize() with queryTime option' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.path == '/time'
          req.respond_with(200, [1_234_567_890_000])
        else
          req.respond_with(200, { 'token' => 'time-synced-token', 'expires' => 1_234_567_890_000 + 3_600_000 })
        end
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')

    # NOTE: per RSA8e and RSA10j an AuthOptions argument supersedes the stored key, so a
    # conforming SDK has no key to sign this token request with. This passes only because
    # ably-ruby keeps the constructor key (see the RSA10j entry in deviations.md).
    client.auth.authorize(nil, query_time: true)

    time_request = captured_requests.find { |r| r.url.path == '/time' }
    expect(time_request).not_to be_nil
  end

  # UTS: rest/unit/RSA10i/authorize-error-propagated-0
  it 'RSA10i - authorize() error handling' do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(401, {
          'error' => { 'code' => 40100, 'statusCode' => 401, 'message' => 'Unauthorized' }
        })
      end
    )
    client = rest_client(mock_http, key: 'invalid.key:secret')

    expect { client.auth.authorize }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40100)
      expect(error.status).to eq(401)
    }
  end
end
