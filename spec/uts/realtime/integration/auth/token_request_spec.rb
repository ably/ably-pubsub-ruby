# frozen_string_literal: true

# Derived from uts/realtime/integration/auth/token_request_test.md in ably/specification.
#
# Spec points: RSA9, RSA9a, RSA9g

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/integration/auth/token_request' do
  # UTS SPEC ERROR: the realtime client comes from the server package, which declares the
  # server side, and Ably refuses a declared server on any token without an
  # x-ably-clientType claim with 40167. createTokenRequest yields an Ably Token, which
  # can't carry the claim, so the connection fails (checked on the sandbox: FAILED, 40167).
  # A JWT can't stand in here, since the TokenRequest is what is under test. Raised as
  # ably/specification#617.
  server_side_token_refused = 'an Ably Token from createTokenRequest cannot carry the x-ably-clientType claim the ' \
                              'server package needs, so the connection fails with 40167 (ably/specification#617)'

  let(:api_key) { sandbox.key_str }

  # UTS: realtime/integration/RSA9a/token-request-server-accepted-0
  it 'RSA9a, RSA9g - createTokenRequest produces server-accepted token', spec_error: server_side_token_refused do
    # Client A creates TokenRequests using the API key
    creator = sandbox_rest_client(api_key)

    # Client B connects using TokenRequests from client A
    client = sandbox_realtime_client(
      auth_callback: lambda do |_params|
        token_request = creator.auth.create_token_request
        token_request
      end,
      auto_connect: false,
      use_binary_protocol: false
    )

    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    expect(client.connection.state).to eq(:connected)
    expect(client.connection.id).not_to be_nil
    expect(client.connection.error_reason).to be_nil

    close_client(client)
  end

  # UTS: realtime/integration/RSA9/token-request-with-clientid-0
  it 'RSA9 - createTokenRequest with clientId', spec_error: server_side_token_refused do
    test_client_id = "token-request-client-#{random_id}"

    creator = sandbox_rest_client(api_key)

    client = sandbox_realtime_client(
      auth_callback: lambda do |_params|
        token_request = creator.auth.create_token_request(client_id: test_client_id)
        token_request
      end,
      client_id: test_client_id,
      auto_connect: false,
      use_binary_protocol: false
    )

    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    expect(client.connection.state).to eq(:connected)
    expect(client.auth.client_id).to eq(test_client_id)

    close_client(client)
  end
end
