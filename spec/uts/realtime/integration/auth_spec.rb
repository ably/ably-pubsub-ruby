# frozen_string_literal: true

# Derived from uts/realtime/integration/auth.md in ably/specification.
#
# Spec points: RTC8, RTC8a, RTC8c, RSA8, RSA7

require 'uts/uts_helper'

# UTS SPEC ERROR: every client here comes from the server package, which declares the
# server side, and Ably refuses a declared server on a token without an
# x-ably-clientType claim with 40167 (checked on the sandbox: a realtime connection on
# such a JWT fails with 40167). Each JWT therefore carries the claim
# (client_type: UTS::SDK_CLIENT_TYPE), as in rest/integration/auth_spec.rb. Raised as
# ably/specification#617.
#
# The specification has no Protocol Variants section, so it runs on JSON only: each client
# passes use_binary_protocol: false, since ably-ruby defaults to msgpack. An AWAIT_STATE the
# specification leaves unbounded waits 15 s, the integration-testing.md bound for
# connection waits.
RSpec.describe 'UTS realtime/integration/auth' do
  def extract_key_name(key_str)
    key_str.split(':').first
  end

  def extract_key_secret(key_str)
    key_str.split(':').last
  end

  let(:api_key) { sandbox.key_str }

  # UTS: realtime/integration/RTC8a/in-band-reauth-connected-0
  it 'RTC8a - In-band reauthorization on CONNECTED client' do
    auth_callback = lambda do |_params|
      generate_jwt(
        key_name: extract_key_name(api_key),
        key_secret: extract_key_secret(api_key),
        client_type: UTS::SDK_CLIENT_TYPE,
        ttl: 3_600_000
      )
    end

    client = sandbox_realtime_client(auth_callback: auth_callback, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    connection_id_before = client.connection.id

    state_changes = []
    client.connection.on { |change| state_changes << change }

    token = client.auth.authorize

    connection_id_after = client.connection.id

    expect(token).not_to be_nil
    expect(token.token).to be_a(String)

    expect(connection_id_after).to eq(connection_id_before)

    # NOTE: listeners run on the dispatch thread, so pending events are processed before
    # the recorded changes are read.
    process_pending_events
    state_transitions = state_changes.select { |c| c.current != c.previous }
    expect(state_transitions).to be_empty

    client.close
  end

  # UTS: realtime/integration/RTC8c/authorize-initiates-connection-0
  it 'RTC8c - authorize() from INITIALIZED initiates connection' do
    # NOTE: features.md RTC8c lists DISCONNECTED, SUSPENDED, FAILED and CLOSED, not
    # INITIALIZED; connecting from INITIALIZED follows from RTC8 ("if not currently
    # connected, to connect with the token"). Translated as written.
    auth_callback = lambda do |_params|
      generate_jwt(
        key_name: extract_key_name(api_key),
        key_secret: extract_key_secret(api_key),
        client_type: UTS::SDK_CLIENT_TYPE,
        ttl: 3_600_000
      )
    end

    client = sandbox_realtime_client(auth_callback: auth_callback, auto_connect: false, use_binary_protocol: false)

    expect(client.connection.state).to eq(:initialized)

    token = client.auth.authorize

    await_state(client.connection, :connected, timeout: 15)

    expect(token).not_to be_nil
    expect(client.connection.state).to eq(:connected)
    expect(client.connection.id).not_to be_nil

    client.close
  end

  # UTS: realtime/integration/RSA8/token-auth-connect-0
  it 'RSA8 - Token auth on realtime connection' do
    auth_callback = lambda do |_params|
      generate_jwt(
        key_name: extract_key_name(api_key),
        key_secret: extract_key_secret(api_key),
        client_type: UTS::SDK_CLIENT_TYPE,
        ttl: 3_600_000
      )
    end

    client = sandbox_realtime_client(auth_callback: auth_callback, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    expect(client.connection.state).to eq(:connected)
    expect(client.connection.id).not_to be_nil
    expect(client.connection.error_reason).to be_nil

    client.close
  end

  # UTS: realtime/integration/RSA7/matching-clientid-succeeds-0
  it 'RSA7 - clientId validation on realtime connection: matching clientId succeeds' do
    test_client_id = "test-client-#{random_id}"

    auth_callback = lambda do |_params|
      generate_jwt(
        key_name: extract_key_name(api_key),
        key_secret: extract_key_secret(api_key),
        client_type: UTS::SDK_CLIENT_TYPE,
        client_id: test_client_id,
        ttl: 3_600_000
      )
    end

    client = sandbox_realtime_client(auth_callback: auth_callback, client_id: test_client_id, auto_connect: false,
                                     use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    expect(client.connection.state).to eq(:connected)
    expect(client.auth.client_id).to eq(test_client_id)

    client.close
  end

  # UTS: realtime/integration/RSA7/mismatched-clientid-fails-1
  it 'RSA7 - clientId validation on realtime connection: mismatched clientId fails' do
    auth_callback = lambda do |_params|
      generate_jwt(
        key_name: extract_key_name(api_key),
        key_secret: extract_key_secret(api_key),
        client_type: UTS::SDK_CLIENT_TYPE,
        client_id: 'token-client-id',
        ttl: 3_600_000
      )
    end

    client = sandbox_realtime_client(auth_callback: auth_callback, client_id: 'wrong-client-id', auto_connect: false,
                                     use_binary_protocol: false)

    # The constructor has no token to compare against, so it does not raise: the server
    # detects the mismatch when the client connects, and the connection fails.
    in_background { client.connect }
    await_state(client.connection, :failed, timeout: 15)

    expect(client.connection.state).to eq(:failed)
    expect(client.connection.error_reason.code).to eq(40102)
  end
end
