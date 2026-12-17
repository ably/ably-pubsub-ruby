# frozen_string_literal: true

# Derived from uts/realtime/integration/connection_lifecycle_test.md in ably/specification.
#
# Spec points: RTN4b, RTN4c, RTN11, RTN12, RTN12a, RTN21

require 'uts/uts_helper'

# The specification has no Protocol Variants section, so it runs on JSON only: each client
# passes use_binary_protocol: false, since ably-ruby defaults to msgpack.
#
# An AWAIT_STATE the test leaves unbounded takes its timeout from the specification's
# "Timeout Handling" notes: 10 s to CONNECTED, 1 s to CLOSING, 5 s to CLOSED. Its AFTER EACH
# cleanup is the harness's: every client a test builds is closed when the test ends.
RSpec.describe 'UTS realtime/integration/connection_lifecycle' do
  let(:api_key) { sandbox.key_str }

  # UTS: realtime/integration/RTN4b/successful-connection-0
  it 'RTN4b, RTN21 - Successful connection establishment' do
    client = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)

    # Client starts in INITIALIZED state
    expect(client.connection.state).to eq(:initialized)

    # Start connection
    in_background { client.connect }

    # Wait for CONNECTING state
    # NOTE: CONNECTING is transient. The await polls between processing pending events, so
    # it relies on the connection still being CONNECTING when it next looks.
    await_state(client.connection, :connecting, timeout: 10)

    # Wait for CONNECTED state (with timeout)
    await_state(client.connection, :connected, timeout: 10)

    # Verify connection properties are set
    expect(client.connection.id).not_to be_nil
    expect(client.connection.key).not_to be_nil

    # Final state is CONNECTED
    expect(client.connection.state).to eq(:connected)

    # Connection ID is a non-empty string
    expect(client.connection.id).to match(/[a-zA-Z0-9_-]+/)

    # Connection key is a non-empty string
    expect(client.connection.key).to match(/[a-zA-Z0-9_!-]+/)

    # No error reason
    expect(client.connection.error_reason).to be_nil

    close_client(client)
  end

  # UTS: realtime/integration/RTN4c/graceful-close-0
  it 'RTN4c, RTN12, RTN12a - Graceful connection close' do
    client = sandbox_realtime_client(api_key, use_binary_protocol: false)

    # Establish connection first
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 10)

    # Close the connection
    in_background { client.connection.close }

    # Should transition through CLOSING
    # NOTE: CLOSING is transient; see the note on CONNECTING in RTN4b.
    await_state(client.connection, :closing, timeout: 1)

    # Should reach CLOSED
    await_state(client.connection, :closed, timeout: 5)

    # Final state is CLOSED
    expect(client.connection.state).to eq(:closed)

    # No error reason (clean close)
    expect(client.connection.error_reason).to be_nil

    # Connection ID is cleared
    expect(client.connection.id).to be_nil

    # Connection key is cleared
    expect(client.connection.key).to be_nil
  end

  # UTS: realtime/integration/RTN11/connect-reconnect-cycle-0
  it 'RTN11, RTN4b - Connect and reconnect cycle' do
    client = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)

    # Initial state
    expect(client.connection.state).to eq(:initialized)

    # First connection
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 10)

    first_connection_id = client.connection.id

    # Close connection
    in_background { client.connection.close }
    await_state(client.connection, :closed, timeout: 5)

    # Reconnect
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 10)

    second_connection_id = client.connection.id

    # Successfully connected twice
    expect(second_connection_id).not_to be_nil

    # Each connection gets a new ID (not a resume)
    expect(first_connection_id).not_to eq(second_connection_id)

    # No errors
    expect(client.connection.error_reason).to be_nil

    close_client(client)
  end
end
