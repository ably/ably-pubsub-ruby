# frozen_string_literal: true

# Derived from uts/realtime/integration/proxy/auth_reauth.md in ably/specification.
#
# Spec points: RTN22, RTC8a

require 'uts/uts_helper'

# Proxy integration tests run through ably/uts-proxy (spec/uts/helpers/proxy.rb). The
# client uses JSON so the proxy can read its frames. The specification's AFTER EACH
# cleanup is the harness's: every client is closed, then every session.
RSpec.describe 'UTS realtime/integration/proxy/auth_reauth' do
  # UTS: realtime/proxy/RTN22/server-initiated-reauth-0
  it 'RTN22, RTC8a - Server-initiated re-authentication' do
    session = create_proxy_session(rules: [])

    # Use authCallback so re-authentication can be observed. The callback generates a JWT
    # token from the sandbox key parts.
    auth_callback_calls = []
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback(calls: auth_callback_calls))

    # Connect through proxy
    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    # Record identity and auth state before injection
    original_connection_id = client.connection.id
    original_auth_callback_count = auth_callback_calls.length
    expect(original_connection_id).not_to be_nil
    expect(original_auth_callback_count).to be >= 1

    # Record state changes from this point
    state_changes = record_state_changes(client.connection)

    # Inject a server-initiated AUTH ProtocolMessage (action 17)
    # This simulates Ably requesting re-authentication
    session.trigger_action('type' => 'inject_to_client', 'message' => { 'action' => 17 })

    # Wait for the SDK to process the AUTH and send its response
    # The authCallback should be invoked, and the SDK should send AUTH back.
    # Allow time for the token request round-trip to the sandbox.
    poll_until('the authCallback to be called again', timeout: 15) do
      auth_callback_calls.length > original_auth_callback_count
    end

    # authCallback was called again (re-authentication triggered)
    expect(auth_callback_calls.length).to eq(original_auth_callback_count + 1)

    # Connection remains CONNECTED (re-auth does not disrupt the connection)
    expect(client.connection.state).to eq(:connected)

    # Connection ID is unchanged (no reconnection occurred)
    expect(client.connection.id).to eq(original_connection_id)

    # No state transitions away from CONNECTED occurred
    non_connected_changes = state_changes.map(&:current).reject { |state| state == :connected }
    expect(non_connected_changes).to be_empty

    # Proxy log shows the SDK sent an AUTH frame (action 17) from client to server
    log = session.get_log
    client_auth_frames = log.select do |event|
      event['type'] == 'ws_frame' && event['direction'] == 'client_to_server' &&
        [17, 'AUTH'].include?(event.dig('message', 'action')) && !event.dig('message', 'auth').nil?
    end
    expect(client_auth_frames.length).to be >= 1
  end
end
