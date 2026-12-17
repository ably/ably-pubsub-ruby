# frozen_string_literal: true

# Derived from uts/realtime/integration/auth/token_renewal_test.md in ably/specification.
#
# Spec points: RSA4b, RTN14b

require 'uts/uts_helper'

# UTS SPEC ERROR: the client comes from the server package, which declares the server
# side, and Ably refuses a declared server on a token without an x-ably-clientType claim
# with 40167. Each JWT therefore carries the claim (client_type: UTS::SDK_CLIENT_TYPE).
# Raised as ably/specification#617.
RSpec.describe 'UTS realtime/integration/auth/token_renewal' do
  def extract_key_name(key_str)
    key_str.split(':').first
  end

  def extract_key_secret(key_str)
    key_str.split(':').last
  end

  let(:api_key) { sandbox.key_str }

  # UTS: realtime/integration/RSA4b/token-renewal-on-expiry-0
  it 'RSA4b, RTN14b - Token renewal on expiry' do
    key_name = extract_key_name(api_key)
    key_secret = extract_key_secret(api_key)
    callback_count = 0

    auth_callback = lambda do |_params|
      callback_count += 1
      if callback_count == 1
        # First token: very short TTL (5 seconds)
        generate_jwt(key_name: key_name, key_secret: key_secret, client_type: UTS::SDK_CLIENT_TYPE, ttl: 5000)
      else
        # Subsequent tokens: long TTL
        generate_jwt(key_name: key_name, key_secret: key_secret, client_type: UTS::SDK_CLIENT_TYPE, ttl: 3_600_000)
      end
    end

    client = sandbox_realtime_client(auth_callback: auth_callback, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    # NOTE: the specification leaves this wait unbounded; 15 s is the integration-testing.md
    # bound for connection waits.
    await_state(client.connection, :connected, timeout: 15)

    initial_connection_id = client.connection.id
    expect(callback_count).to eq(1)

    # The server sends a DISCONNECTED with a token error once the token expires. The client
    # should renew and reconnect on its own.
    poll_until('the authCallback to be called again', interval: 1, timeout: 30) { callback_count >= 2 }

    await_state(client.connection, :connected, timeout: 15)

    expect(callback_count).to be >= 2
    expect(client.connection.state).to eq(:connected)

    close_client(client)
  end
end
