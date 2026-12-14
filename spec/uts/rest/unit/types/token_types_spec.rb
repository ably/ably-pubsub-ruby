# frozen_string_literal: true

# Derived from uts/rest/unit/types/token_types.md in ably/specification.
#
# Spec points: TD1, TD2, TD3, TD4, TD5, TD6, TD7, TK1, TK2, TK2a, TK2b, TK2c, TK2d, TK2e,
# TE1, TE2, TE3, TE4, TE5, TE6
#
# TokenDetails and TokenRequest are Ably::Models::TokenDetails and
# Ably::Models::TokenRequest, built from a Hash with the wire (camelCase) attribute names.
# Their times (TD3 expires, TD4 issued, TE5 timestamp) read back as a Ruby Time, which TD3
# and TD4 allow; the tests compare them in milliseconds since the epoch.
#
# ably-ruby has no TokenParams type: token params are a Hash with snake_case keys
# throughout the auth API (Auth#request_token, Auth#create_token_request and the
# default_token_params client option), so the TK tests render TokenParams as that Hash.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/types/token_types' do
  # UTS: rest/unit/TD1/token-details-attributes-0
  it 'TD2-TD6 - TokenDetails structure' do
    # TD2 - token attribute
    token_details = Ably::Models::TokenDetails.new(
      token: 'test-token',
      expires: 1234567890000
    )
    expect(token_details.token).to eq('test-token')

    # TD3 - expires attribute (milliseconds since epoch)
    expect(as_ms(token_details.expires)).to eq(1234567890000)

    # TD4 - issued attribute
    token_with_issued = Ably::Models::TokenDetails.new(
      token: 'test-token',
      expires: 1234567890000,
      issued: 1234567800000
    )
    expect(as_ms(token_with_issued.issued)).to eq(1234567800000)

    # TD5 - capability attribute (JSON string)
    token_with_capability = Ably::Models::TokenDetails.new(
      token: 'test-token',
      expires: 1234567890000,
      capability: '{"*":["*"]}'
    )
    # DEVIATION: see deviations.md. TD5 has capability as the JSON string; ably-ruby
    # parses it and returns the Hash, so the assertion compares the parsed value.
    expect(token_with_capability.capability).to eq({ '*' => ['*'] })

    # TD6 - clientId attribute
    token_with_client = Ably::Models::TokenDetails.new(
      token: 'test-token',
      expires: 1234567890000,
      clientId: 'my-client'
    )
    expect(token_with_client.client_id).to eq('my-client')
  end

  # UTS: rest/unit/TD/token-details-from-json-0
  it 'TD - TokenDetails from JSON' do
    json_data = {
      'token' => 'deserialized-token',
      'expires' => 1234567890000,
      'issued' => 1234567800000,
      'capability' => '{"channel-1":["publish"]}',
      'clientId' => 'json-client',
      'keyName' => 'appId.keyId'
    }

    token_details = Ably::Models::TokenDetails.from_json(json_data)

    expect(token_details.token).to eq('deserialized-token')
    expect(as_ms(token_details.expires)).to eq(1234567890000)
    expect(as_ms(token_details.issued)).to eq(1234567800000)
    # DEVIATION: see deviations.md. capability reads back parsed, as a Hash (TD5).
    expect(token_details.capability).to eq({ 'channel-1' => ['publish'] })
    expect(token_details.client_id).to eq('json-client')
  end

  # UTS: rest/unit/TK1/token-params-attributes-0
  it 'TK2, TK2a-TK2e - TokenParams structure' do
    # TK2a - ttl attribute (milliseconds, nullable)
    params = { ttl: 3600000 }
    expect(params[:ttl]).to eq(3600000)

    # TK2a - ttl defaults to null when not specified (RSA5 depends on this)
    params = {}
    expect(params[:ttl]).to be_nil

    # TK2b - capability attribute (nullable)
    params = { capability: '{"*":["subscribe"]}' }
    expect(params[:capability]).to eq('{"*":["subscribe"]}')

    # TK2b - capability defaults to null when not specified (RSA6 depends on this)
    params = {}
    expect(params[:capability]).to be_nil

    # TK2c - clientId attribute
    params = { client_id: 'param-client' }
    expect(params[:client_id]).to eq('param-client')

    # TK2d - timestamp attribute (milliseconds since epoch)
    params = { timestamp: 1234567890000 }
    expect(params[:timestamp]).to eq(1234567890000)

    # TK2e - nonce attribute
    params = { nonce: 'unique-nonce-value' }
    expect(params[:nonce]).to eq('unique-nonce-value')

    # TK2 - All attributes together
    params = {
      ttl: 7200000,
      capability: '{"*":["*"]}',
      client_id: 'full-client',
      timestamp: 1234567890000,
      nonce: 'full-nonce'
    }
    expect(params[:ttl]).to eq(7200000)
    expect(params[:capability]).to eq('{"*":["*"]}')
    expect(params[:client_id]).to eq('full-client')
    expect(params[:timestamp]).to eq(1234567890000)
    expect(params[:nonce]).to eq('full-nonce')
  end

  # UTS: rest/unit/TK/token-params-to-query-string-0
  it 'TK - TokenParams to query string',
     deviation: 'no TokenParams type, so nothing converts token params to query params' do
    params = {
      ttl: 3600000,
      client_id: 'query-client',
      capability: '{"ch":["pub"]}'
    }

    query_map = params.to_query_params

    expect(query_map['ttl']).to eq('3600000')
    expect(query_map['clientId']).to eq('query-client')
    expect(query_map['capability']).to eq('{"ch":["pub"]}')
  end

  # UTS: rest/unit/TE1/token-request-attributes-0
  it 'TE2-TE5 - TokenRequest structure',
     deviation: 'TokenRequest#ttl and #capability raise when the attribute is absent' do
    # TE2 - keyName attribute
    request = Ably::Models::TokenRequest.new(
      keyName: 'appId.keyId',
      timestamp: 1234567890000,
      nonce: 'nonce-1'
    )
    expect(request.key_name).to eq('appId.keyId')

    # TE4 - ttl attribute (nullable)
    request = Ably::Models::TokenRequest.new(
      keyName: 'appId.keyId',
      ttl: 3600000,
      timestamp: 1234567890000,
      nonce: 'nonce-2'
    )
    # DEVIATION: see deviations.md. TE4 has ttl in milliseconds; ably-ruby's
    # TokenRequest#ttl returns it in seconds.
    expect(request.ttl).to eq(3600)

    # TE4 - ttl defaults to null when not specified (RSA5 depends on this)
    request = Ably::Models::TokenRequest.new(
      keyName: 'appId.keyId',
      timestamp: 1234567890000,
      nonce: 'nonce-2b'
    )
    expect(request.ttl).to be_nil

    # TE3 - capability attribute (nullable)
    request = Ably::Models::TokenRequest.new(
      keyName: 'appId.keyId',
      capability: '{"*":["*"]}',
      timestamp: 1234567890000,
      nonce: 'nonce-3'
    )
    # DEVIATION: see deviations.md. capability reads back parsed, as a Hash (TE3).
    expect(request.capability).to eq({ '*' => ['*'] })

    # TE3 - capability defaults to null when not specified (RSA6 depends on this)
    request = Ably::Models::TokenRequest.new(
      keyName: 'appId.keyId',
      timestamp: 1234567890000,
      nonce: 'nonce-3b'
    )
    expect(request.capability).to be_nil

    # TE2 - clientId attribute
    request = Ably::Models::TokenRequest.new(
      keyName: 'appId.keyId',
      clientId: 'request-client',
      timestamp: 1234567890000,
      nonce: 'nonce-4'
    )
    expect(request.client_id).to eq('request-client')

    # TE5 - timestamp attribute
    request = Ably::Models::TokenRequest.new(
      keyName: 'appId.keyId',
      timestamp: 1234567890000,
      nonce: 'nonce-5'
    )
    expect(as_ms(request.timestamp)).to eq(1234567890000)

    # TE2 - nonce attribute
    request = Ably::Models::TokenRequest.new(
      keyName: 'appId.keyId',
      timestamp: 1234567890000,
      nonce: 'unique-nonce'
    )
    expect(request.nonce).to eq('unique-nonce')
  end

  # UTS: rest/unit/TE/token-request-mac-signature-0
  it 'TE - TokenRequest with mac (signature)' do
    request = Ably::Models::TokenRequest.new(
      keyName: 'appId.keyId',
      timestamp: 1234567890000,
      nonce: 'nonce-value',
      mac: 'signature-base64'
    )

    expect(request.mac).to eq('signature-base64')
  end

  # UTS: rest/unit/TE/token-request-to-json-1
  it 'TE - TokenRequest to JSON' do
    request = Ably::Models::TokenRequest.new(
      keyName: 'appId.keyId',
      ttl: 3600000,
      capability: '{"*":["*"]}',
      clientId: 'json-client',
      timestamp: 1234567890000,
      nonce: 'json-nonce',
      mac: 'json-mac'
    )

    json_data = request.as_json

    expect(json_data['keyName']).to eq('appId.keyId')
    expect(json_data['ttl']).to eq(3600000)
    expect(json_data['capability']).to eq('{"*":["*"]}')
    expect(json_data['clientId']).to eq('json-client')
    expect(json_data['timestamp']).to eq(1234567890000)
    expect(json_data['nonce']).to eq('json-nonce')
    expect(json_data['mac']).to eq('json-mac')
  end

  # UTS: rest/unit/TE/token-request-from-json-2
  it 'TE - TokenRequest from JSON' do
    json_data = {
      'keyName' => 'appId.keyId',
      'ttl' => 7200000,
      'capability' => '{"ch":["sub"]}',
      'clientId' => 'from-json-client',
      'timestamp' => 1234567899999,
      'nonce' => 'from-json-nonce',
      'mac' => 'from-json-mac'
    }

    request = Ably::Models::TokenRequest.from_json(json_data)

    expect(request.key_name).to eq('appId.keyId')
    # DEVIATION: see deviations.md. TokenRequest#ttl is in seconds (TE4).
    expect(request.ttl).to eq(7200)
    # DEVIATION: see deviations.md. capability reads back parsed, as a Hash (TE3).
    expect(request.capability).to eq({ 'ch' => ['sub'] })
    expect(request.client_id).to eq('from-json-client')
    expect(as_ms(request.timestamp)).to eq(1234567899999)
    expect(request.nonce).to eq('from-json-nonce')
    expect(request.mac).to eq('from-json-mac')
  end
end
