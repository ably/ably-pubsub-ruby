# frozen_string_literal: true

# Derived from uts/rest/unit/auth/revoke_tokens.md in ably/specification.
#
# Spec points: RSA17, RSA17b, RSA17c, RSA17d, RSA17e, RSA17f, RSA17g, BAR2, TRS2, TRF2
#
# ably-ruby has no Auth#revoke_tokens, no TokenRevocationTargetSpecifier and no token
# revocation result types, so every test here is gated as a deviation. Each is written
# against the API the specification describes, spelled the Ruby way:
# client.auth.revoke_tokens(targets, issued_before:, allow_reauth_margin:) returning a
# result with success_count, failure_count and results.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/auth/revoke_tokens' do
  unimplemented = 'Auth#revoke_tokens (RSA17) is not implemented'

  # The specification's TokenRevocationTargetSpecifier(type:, value:).
  def target(type, value)
    Ably::Models::TokenRevocationTargetSpecifier.new(type: type, value: value)
  end

  # TRS2b and TRS2c make appliesAt and issuedBefore Times; the wire carries milliseconds.
  def time_from_ms(ms)
    Time.at(Rational(ms, 1000))
  end

  # UTS: rest/unit/RSA17g/sends-post-correct-path-0
  it 'RSA17g - revokeTokens sends POST request to correct path', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {
          'successCount' => 1,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret')

    client.auth.revoke_tokens([target('clientId', 'alice')])

    expect(captured_requests.length).to eq(1)
    expect(captured_requests[0].method).to eq('POST')
    expect(captured_requests[0].url.path).to eq('/keys/appId.keyName/revokeTokens')
  end

  # UTS: rest/unit/RSA17b/single-specifier-targets-0
  it 'RSA17b - single specifier sent as targets array', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {
          'successCount' => 1,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret', use_binary_protocol: false)

    client.auth.revoke_tokens([target('clientId', 'alice')])

    request_body = JSON.parse(captured_requests[0].body)
    expect(request_body['targets']).to eq(['clientId:alice'])
  end

  # UTS: rest/unit/RSA17b/multiple-specifier-types-1
  it 'RSA17b - multiple specifiers with different types', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {
          'successCount' => 3,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 },
            { 'target' => 'revocationKey:group-1', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 },
            { 'target' => 'channel:secret', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret', use_binary_protocol: false)

    client.auth.revoke_tokens([
      target('clientId', 'alice'),
      target('revocationKey', 'group-1'),
      target('channel', 'secret')
    ])

    request_body = JSON.parse(captured_requests[0].body)
    expect(request_body['targets']).to eq(['clientId:alice', 'revocationKey:group-1', 'channel:secret'])
  end

  # UTS: rest/unit/RSA17c/all-success-result-0
  it 'RSA17c - all success result', deviation: unimplemented do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(201, {
          'successCount' => 2,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 },
            { 'target' => 'clientId:bob', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000002000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret')

    result = client.auth.revoke_tokens([
      target('clientId', 'alice'),
      target('clientId', 'bob')
    ])

    expect(result.success_count).to eq(2)
    expect(result.failure_count).to eq(0)
    expect(result.results.length).to eq(2)
  end

  # UTS: rest/unit/RSA17c/mixed-success-failure-1
  it 'RSA17c - mixed success and failure result', deviation: unimplemented do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(201, {
          'successCount' => 1,
          'failureCount' => 1,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 },
            { 'target' => 'invalidType:abc', 'error' => { 'code' => 40000, 'statusCode' => 400, 'message' => 'Invalid target type' } }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret')

    result = client.auth.revoke_tokens([
      target('clientId', 'alice'),
      target('invalidType', 'abc')
    ])

    expect(result.success_count).to eq(1)
    expect(result.failure_count).to eq(1)
    expect(result.results.length).to eq(2)
  end

  # UTS: rest/unit/RSA17c/all-failure-result-2
  it 'RSA17c - all failure result', deviation: unimplemented do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, {
          'successCount' => 0,
          'failureCount' => 2,
          'results' => [
            { 'target' => 'invalidType:foo', 'error' => { 'code' => 40000, 'statusCode' => 400, 'message' => 'Invalid target type' } },
            { 'target' => 'invalidType:bar', 'error' => { 'code' => 40000, 'statusCode' => 400, 'message' => 'Invalid target type' } }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret')

    result = client.auth.revoke_tokens([
      target('invalidType', 'foo'),
      target('invalidType', 'bar')
    ])

    expect(result.success_count).to eq(0)
    expect(result.failure_count).to eq(2)
    expect(result.results.length).to eq(2)
  end

  # UTS: rest/unit/TRS2/success-result-attributes-0
  it 'TRS2 - success result contains target, appliesAt, and issuedBefore', deviation: unimplemented do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(201, {
          'successCount' => 1,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret')

    result = client.auth.revoke_tokens([target('clientId', 'alice')])

    success = result.results[0]
    expect(success).to be_a(Ably::Models::TokenRevocationSuccessResult)
    expect(success.target).to eq('clientId:alice')
    # UTS SPEC ERROR: the specification compares with milliseconds; TRS2b/TRS2c type both
    # as Time, which is how ably-ruby exposes every other timestamp (TokenDetails#expires,
    # say). Raised as ably/specification#611.
    expect(success.issued_before).to eq(time_from_ms(1700000000000))
    expect(success.applies_at).to eq(time_from_ms(1700000001000))
  end

  # UTS: rest/unit/TRF2/failure-result-attributes-0
  it 'TRF2 - failure result contains target and error', deviation: unimplemented do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(200, {
          'successCount' => 0,
          'failureCount' => 1,
          'results' => [
            { 'target' => 'invalidType:abc', 'error' => { 'code' => 40000, 'statusCode' => 400, 'message' => 'Invalid target type' } }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret')

    result = client.auth.revoke_tokens([target('invalidType', 'abc')])

    failure = result.results[0]
    expect(failure).to be_a(Ably::Models::TokenRevocationFailureResult)
    expect(failure.target).to eq('invalidType:abc')
    expect(failure.error).to be_a(Ably::Models::ErrorInfo)
    expect(failure.error.code).to eq(40000)
    expect(failure.error.status_code).to eq(400)
    expect(failure.error.message).to include('Invalid target type')
  end

  # UTS: rest/unit/RSA17d/token-auth-revoke-rejected-0
  it 'RSA17d - token auth client fails with 40162', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'successCount' => 0, 'failureCount' => 0, 'results' => [] })
      end
    )
    client = rest_client(mock_http, token: 'a.token.string')

    expect { client.auth.revoke_tokens([target('clientId', 'alice')]) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40162)
      expect(error.status).to eq(401)
    }

    # No HTTP request should have been made
    expect(captured_requests.length).to eq(0)
  end

  # UTS: rest/unit/RSA17d/use-token-auth-revoke-rejected-1
  it 'RSA17d - token auth via useTokenAuth flag fails with 40162', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, { 'successCount' => 0, 'failureCount' => 0, 'results' => [] })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret', use_token_auth: true)

    expect { client.auth.revoke_tokens([target('clientId', 'alice')]) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40162)
      expect(error.status).to eq(401)
    }
    expect(captured_requests.length).to eq(0)
  end

  # UTS: rest/unit/RSA17e/issued-before-included-0
  it 'RSA17e - issuedBefore included in request body', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {
          'successCount' => 1,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1699999000000, 'appliesAt' => 1700000001000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret', use_binary_protocol: false)

    client.auth.revoke_tokens([target('clientId', 'alice')], issued_before: 1699999000000)

    request_body = JSON.parse(captured_requests[0].body)
    expect(request_body['issuedBefore']).to eq(1699999000000)
  end

  # UTS: rest/unit/RSA17e/issued-before-omitted-1
  it 'RSA17e - issuedBefore omitted when not provided', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {
          'successCount' => 1,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret', use_binary_protocol: false)

    client.auth.revoke_tokens([target('clientId', 'alice')])

    request_body = JSON.parse(captured_requests[0].body)
    expect(request_body).not_to include('issuedBefore')
  end

  # UTS: rest/unit/RSA17f/reauth-margin-included-0
  it 'RSA17f - allowReauthMargin included when true', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {
          'successCount' => 1,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000030000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret', use_binary_protocol: false)

    client.auth.revoke_tokens([target('clientId', 'alice')], allow_reauth_margin: true)

    request_body = JSON.parse(captured_requests[0].body)
    expect(request_body['allowReauthMargin']).to eq(true)
  end

  # UTS: rest/unit/RSA17f/reauth-margin-omitted-1
  it 'RSA17f - allowReauthMargin omitted when not provided', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {
          'successCount' => 1,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret', use_binary_protocol: false)

    client.auth.revoke_tokens([target('clientId', 'alice')])

    request_body = JSON.parse(captured_requests[0].body)
    expect(request_body).not_to include('allowReauthMargin')
  end

  # UTS: rest/unit/RSA17f/both-options-together-2
  it 'RSA17f - both issuedBefore and allowReauthMargin together', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {
          'successCount' => 1,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1699999000000, 'appliesAt' => 1700000030000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret', use_binary_protocol: false)

    client.auth.revoke_tokens(
      [target('clientId', 'alice')],
      issued_before: 1699999000000, allow_reauth_margin: true
    )

    request_body = JSON.parse(captured_requests[0].body)
    expect(request_body['targets']).to eq(['clientId:alice'])
    expect(request_body['issuedBefore']).to eq(1699999000000)
    expect(request_body['allowReauthMargin']).to eq(true)
  end

  # UTS: rest/unit/RSA17/server-error-propagated-0
  it 'RSA17 - server error is propagated as an error', deviation: unimplemented do
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        req.respond_with(500, {
          'error' => { 'code' => 50000, 'statusCode' => 500, 'message' => 'Internal error' }
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret')

    expect { client.auth.revoke_tokens([target('clientId', 'alice')]) }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(50000)
      expect(error.status).to eq(500)
    }
  end

  # UTS: rest/unit/RSA17/request-uses-basic-auth-0
  it 'RSA17 - request uses Basic authentication', deviation: unimplemented do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(201, {
          'successCount' => 1,
          'failureCount' => 0,
          'results' => [
            { 'target' => 'clientId:alice', 'issuedBefore' => 1700000000000, 'appliesAt' => 1700000001000 }
          ]
        })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyName:keySecret')

    client.auth.revoke_tokens([target('clientId', 'alice')])

    expect(captured_requests[0].headers['Authorization']).to start_with('Basic ')
  end
end
