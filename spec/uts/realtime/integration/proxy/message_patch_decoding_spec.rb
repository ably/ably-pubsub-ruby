# frozen_string_literal: true

# Derived from uts/realtime/integration/proxy/message_patch_decoding.md in ably/specification.
#
# Spec points: MPD4, TM2v

require 'uts/uts_helper'

# Proxy integration tests run through ably/uts-proxy (spec/uts/helpers/proxy.rb). The
# client uses JSON so the proxy can read its frames. The specification's AFTER EACH
# cleanup is the harness's: every client is closed, then every session.
#
# The proxy injects the MESSAGE_PATCH itself, so the sandbox delivering a realtime patch
# as a MESSAGE_UPDATE (see spec/uts/deviations.md) doesn't affect this test.
RSpec.describe 'UTS realtime/integration/proxy/message_patch_decoding' do
  let(:action) { Ably::Models::Message::ACTION }

  # UTS: realtime/proxy/MPD4/unknown-operation-kept-0
  it 'MPD4, TM2v - Received patch operation with an unknown op is kept' do
    channel_name = "message-patch-unknown-op-#{random_id}"

    # A clean passthrough session: the patch is injected imperatively once attached
    session = create_proxy_session(rules: [])

    # NOTE: the specification gives key:, which RSC18 refuses without TLS; a JWT authCallback stands in.
    client = proxy_realtime_client(session, auth_callback: jwt_auth_callback)

    in_background { client.connect }
    await_state(client.connection, :connected, timeout: 15)

    channel = client.channels.get(channel_name)
    received = []
    channel.subscribe { |msg| received << msg }
    channel.attach

    channel_state_changes = record_state_changes(channel)

    # Inject a MESSAGE_PATCH with an operation whose op is unknown
    session.trigger_action(
      'type' => 'inject_to_client',
      'message' => {
        'action' => 15,
        'channel' => channel_name,
        'id' => 'injected:0',
        'timestamp' => 1_700_000_000_000,
        'messages' => [{
          'action' => 6,
          'serial' => 'msg-serial-1',
          'version' => { 'serial' => 'version-serial-2', 'timestamp' => 1_700_000_000_000 },
          'patches' => {
            'data' => [
              { 'op' => 'append', 'path' => '/text', 'data' => 'lo' },
              { 'op' => 'move', 'path' => '/a' }
            ]
          }
        }]
      }
    )

    poll_until('the injected patch', timeout: 10) { received.length >= 1 }

    # A real message published afterwards still arrives, so the channel is still working
    channel.publish('after', 'still-working')

    poll_until('the message published afterwards', timeout: 10) { received.length >= 2 }

    # The patch was delivered with both of its operations, in order
    patch = received[0]
    expect(patch.action).to eq(action.MessagePatch)
    expect(patch.serial).to eq('msg-serial-1')
    expect(patch.version.serial).to eq('version-serial-2')

    ops = patch.patches.data
    expect(ops.length).to eq(2)
    expect(ops[0].op).to eq('append')
    expect(ops[0].path).to eq('/text')
    expect(ops[0].data).to eq('lo')

    # The unknown operation is kept as received
    expect(ops[1].op).to eq('move')
    expect(ops[1].path).to eq('/a')
    expect(ops[1].data).to be_nil
    expect(ops[1].encoding).to be_nil

    # The message published afterwards arrived
    expect(received[1].name).to eq('after')
    expect(received[1].data).to eq('still-working')

    # Neither the channel nor the connection changed state or failed
    expect(channel_state_changes.length).to eq(0)
    expect(channel.state).to eq(:attached)
    expect(channel.error_reason).to be_nil
    expect(client.connection.state).to eq(:connected)
  end
end
