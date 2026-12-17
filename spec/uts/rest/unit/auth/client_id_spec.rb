# frozen_string_literal: true

# Derived from uts/rest/unit/auth/client_id.md in ably/specification.
#
# Spec points: RSA7, RSA7a, RSA7b, RSA7c, RSA12, RSA12a, RSA12b, RSA15, RSA15a, RSA15b, RSA15c

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/auth/client_id' do
  # The specifications' channel status response, used by most tests here.
  def channel_status_mock
    UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, { 'channelId' => 'test', 'status' => { 'isActive' => true } }) }
    )
  end

  # UTS: rest/unit/RSA7a/clientid-from-options-0
  it 'RSA7a - clientId from ClientOptions' do
    # The specification installs no mock: nothing here makes a request.
    client = rest_client(channel_status_mock, key: 'appId.keyId:keySecret', client_id: 'my-client-id')

    expect(client.auth.client_id).to eq('my-client-id')
  end

  # UTS: rest/unit/RSA7b/clientid-from-token-details-0
  it 'RSA7b - clientId from TokenDetails' do
    client = rest_client(
      channel_status_mock,
      token_details: Ably::Models::TokenDetails.new(
        token: 'token-with-clientId',
        expires: now_ms + 3_600_000,
        clientId: 'token-client-id'
      )
    )

    expect(client.auth.client_id).to eq('token-client-id')
  end

  # UTS: rest/unit/RSA7b/clientid-from-callback-token-1
  it 'RSA7b - clientId from authCallback TokenDetails' do
    client = rest_client(
      channel_status_mock,
      auth_callback: lambda do |_params|
        Ably::Models::TokenDetails.new(
          token: 'callback-token',
          expires: now_ms + 3_600_000,
          clientId: 'callback-client-id'
        )
      end
    )

    client.channels.get('test').status

    expect(client.auth.client_id).to eq('callback-client-id')
  end

  # UTS: rest/unit/RSA7c/clientid-null-unidentified-0
  it 'RSA7c - clientId null when unidentified' do
    # The specification installs no mock: nothing here makes a request.
    client = rest_client(channel_status_mock, key: 'appId.keyId:keySecret')

    expect(client.auth.client_id).to be_nil
  end

  # UTS: rest/unit/RSA7c/clientid-null-unidentified-token-1
  it 'RSA7c - clientId null with unidentified token' do
    client = rest_client(
      channel_status_mock,
      token_details: Ably::Models::TokenDetails.new(token: 'token-without-clientId', expires: now_ms + 3_600_000)
    )

    expect(client.auth.client_id).to be_nil
  end

  # UTS: rest/unit/RSA12a/clientid-passed-to-callback-0
  it 'RSA12a - clientId passed to authCallback in TokenParams',
     deviation: 'a token with no clientId is rejected as incompatible with a ClientOptions clientId' do
    received_params = []

    mock_auth_callback = lambda do |params|
      received_params << params
      Ably::Models::TokenDetails.new(token: 'tok', expires: now_ms + 3_600_000)
    end

    client = rest_client(channel_status_mock, auth_callback: mock_auth_callback, client_id: 'library-client-id')

    client.channels.get('test').status

    expect(received_params.length).to be >= 1
    expect(received_params[0][:client_id]).to eq('library-client-id')
  end

  # UTS: rest/unit/RSA12b/clientid-sent-to-authurl-0
  it 'RSA12b - clientId sent to authUrl',
     deviation: 'authUrl TokenDetails read as a TokenRequest; TokenParams sent to the authUrl in snake_case' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        if req.url.host == 'auth.example.com'
          req.respond_with(200, { 'token' => 'url-token', 'expires' => now_ms + 3_600_000 },
                           { 'Content-Type' => 'application/json' })
        else
          req.respond_with(200, { 'channelId' => 'test', 'status' => { 'isActive' => true } })
        end
      end
    )
    client = rest_client(mock_http, auth_url: 'https://auth.example.com/token', client_id: 'url-client-id')

    client.channels.get('test').status

    auth_request = captured_requests[0]
    expect(auth_request.url.host).to eq('auth.example.com')

    if auth_request.method == 'GET'
      expect(auth_request.url.query_params['clientId']).to eq('url-client-id')
    else
      body_params = URI.decode_www_form(auth_request.body).to_h
      expect(body_params['clientId']).to eq('url-client-id')
    end
  end

  # UTS: rest/unit/RSA7/clientid-updated-after-authorize-0
  it 'RSA7 - clientId updated after authorize()',
     deviation: 'a clientId learned from a token is treated as immutable' do
    token_count = 0

    mock_auth_callback = lambda do |_params|
      token_count += 1
      Ably::Models::TokenDetails.new(
        token: "token-#{token_count}",
        expires: now_ms + 3_600_000,
        clientId: "client-#{token_count}"
      )
    end

    client = rest_client(channel_status_mock, auth_callback: mock_auth_callback)

    client.channels.get('test').status

    expect(client.auth.client_id).to eq('client-1')

    client.auth.authorize

    expect(client.auth.client_id).to eq('client-2')
  end

  # UTS: rest/unit/RSA12/wildcard-clientid-0
  it 'RSA12 - Wildcard clientId' do
    client = rest_client(
      channel_status_mock,
      token_details: Ably::Models::TokenDetails.new(token: 'wildcard-token', expires: now_ms + 3_600_000, clientId: '*')
    )

    expect(client.auth.client_id).to eq('*')
  end

  # UTS: rest/unit/RSA7/clientid-mismatch-error-1
  it 'RSA7 - clientId consistency between ClientOptions and token',
     deviation: 'a mismatched token clientId is swallowed at construction; first use fails with an unrelated error' do
    # The specification's Setup and Test Steps cover case 2 of its table only. Its note
    # leaves the timing open (constructor or first use), so both are inside the expectation.
    expect {
      client = rest_client(
        channel_status_mock,
        client_id: 'client-a',
        token_details: Ably::Models::TokenDetails.new(
          token: 'mismatched-token',
          expires: now_ms + 3_600_000,
          clientId: 'client-b'
        )
      )
      client.channels.get('test').status
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.message.include?('clientId') || error.message.include?('mismatch')).to be(true)
    }
  end

  # UTS: rest/unit/RSA15a/token-clientid-must-match-0
  it 'RSA15a - Token clientId must match ClientOptions clientId',
     spec_error: 'requires the constructor to throw; RSA15c and the RSA7 note place the error after an auth request' do
    mock_http = channel_status_mock

    client_match = rest_client(
      mock_http,
      client_id: 'my-client',
      token_details: Ably::Models::TokenDetails.new(token: 'matching-token', expires: now_ms + 3_600_000, clientId: 'my-client')
    )

    error = nil
    expect {
      rest_client(
        mock_http,
        client_id: 'my-client',
        token_details: Ably::Models::TokenDetails.new(
          token: 'mismatched-token',
          expires: now_ms + 3_600_000,
          clientId: 'other-client'
        )
      )
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    expect(client_match.auth.client_id).to eq('my-client')
    expect(error.code).to eq(40102)
  end

  # UTS: rest/unit/RSA15b/wildcard-token-permits-any-0
  it 'RSA15b - Wildcard token clientId permits any ClientOptions clientId' do
    client = rest_client(
      channel_status_mock,
      client_id: 'any-client',
      token_details: Ably::Models::TokenDetails.new(token: 'wildcard-token', expires: now_ms + 3_600_000, clientId: '*')
    )

    expect(client.auth.client_id).to eq('any-client')
  end

  # UTS: rest/unit/RSA15c/incompatible-clientid-error-0
  it 'RSA15c - Incompatible clientId results in error (REST)',
     deviation: 'a mismatched token clientId is swallowed at construction; first use fails with an unrelated error' do
    # NOTE: the specification gives no steps of its own. Its REST case reads "See RSA15a
    # mismatch case above — the REST client raises an error with code 40102". RSA15c puts
    # the error after an auth request, and the RSA7 note leaves the timing open, so both
    # construction and the first authenticated request are inside the expectation. The
    # Realtime case is derived from realtime/integration/auth.md, in
    # spec/uts/realtime/integration/auth_spec.rb.
    expect {
      client = rest_client(
        channel_status_mock,
        client_id: 'my-client',
        token_details: Ably::Models::TokenDetails.new(
          token: 'mismatched-token',
          expires: now_ms + 3_600_000,
          clientId: 'other-client'
        )
      )
      client.channels.get('test').status
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40102)
    }
  end
end
