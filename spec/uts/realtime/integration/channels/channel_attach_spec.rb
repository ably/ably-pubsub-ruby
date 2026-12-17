# frozen_string_literal: true

# Derived from uts/realtime/integration/channels/channel_attach_test.md in ably/specification.
#
# Spec points: RTL4, RTL4c, RTL5, RTL5d, RTL14

require 'uts/uts_helper'

# An AWAIT_STATE the specification leaves unbounded waits 15 s, the integration-testing.md
# bound for connection waits.
RSpec.describe 'UTS realtime/integration/channels/channel_attach' do
  let(:api_key) { sandbox.key_str }

  # Key at index 1 is restricted to the "cansubscribe:*", "canpublish:*",
  # "canpublish:andpresence", "pushenabled:*" and "pushenabled:admin:*" channels; it grants
  # nothing on any other channel.
  let(:restricted_key) { sandbox.key(1).key_str }

  # UTS: realtime/integration/RTL4c/attach-succeeds-0
  it 'RTL4c - Attach succeeds' do
    channel_name = "attach-RTL4c-#{random_id}"

    client = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    channel = client.channels.get(channel_name)
    expect(channel.state).to eq(:initialized)

    channel.attach

    expect(channel.state).to eq(:attached)
    expect(channel.error_reason).to be_nil

    close_client(client)
  end

  # UTS: realtime/integration/RTL5d/detach-succeeds-0
  it 'RTL5d - Detach succeeds' do
    channel_name = "detach-RTL5d-#{random_id}"

    client = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    channel = client.channels.get(channel_name)
    channel.attach
    expect(channel.state).to eq(:attached)

    channel.detach

    expect(channel.state).to eq(:detached)

    close_client(client)
  end

  # UTS: realtime/integration/RTL14/insufficient-capability-failed-0
  it 'RTL14 - Insufficient capability causes channel FAILED' do
    # Outside every channel the restricted key's capability names
    channel_name = "attach-RTL14-#{random_id}"

    client = sandbox_realtime_client(restricted_key, auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    channel = client.channels.get(channel_name)

    # The server answers the ATTACH with a channel-scoped ERROR
    expect { channel.attach }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40160)
      expect(error.status).to eq(401)
    }

    # The channel transitioned to FAILED with errorReason set
    expect(channel.state).to eq(:failed)
    expect(channel.error_reason).not_to be_nil
    expect(channel.error_reason.code).to eq(40160)
    expect(channel.error_reason.status_code).to eq(401)

    # Connection should remain connected (channel-scoped error)
    expect(client.connection.state).to eq(:connected)

    close_client(client)
  end
end
