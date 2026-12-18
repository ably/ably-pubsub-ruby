# frozen_string_literal: true

# Derived from uts/realtime/integration/presence/presence_sync_test.md in ably/specification.
#
# Spec points: RTP2, RTP11a

require 'uts/uts_helper'

# An AWAIT_STATE the specification leaves unbounded waits 15 s, the integration-testing.md
# bound for connection waits.
RSpec.describe 'UTS realtime/integration/presence/presence_sync' do
  let(:api_key) { sandbox.key_str }

  # UTS: realtime/integration/RTP2/sync-delivers-members-0
  it 'RTP2, RTP11a - Presence SYNC delivers existing members' do
    channel_name = "presence-sync-#{random_id}"

    client_a = sandbox_realtime_client(api_key, client_id: 'sync-member-a', auto_connect: false, use_binary_protocol: false)
    client_b = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)

    # Connect client A and enter presence
    in_background { client_a.connect }
    await_state(client_a.connection, :connected, timeout: 15)

    channel_a = client_a.channels.get(channel_name)
    channel_a.attach
    channel_a.presence.enter('sync-data')

    # Now connect client B: client A is already present
    in_background { client_b.connect }
    await_state(client_b.connection, :connected, timeout: 15)

    channel_b = client_b.channels.get(channel_name)
    channel_b.attach

    # presence.get() waits for SYNC to complete (RTP11a)
    members = channel_b.presence.get

    expect(members.length).to eq(1)
    expect(members[0].client_id).to eq('sync-member-a')
    expect(members[0].data).to eq('sync-data')
    expect(members[0].action).to eq(:present)

    close_client(client_a)
    close_client(client_b)
  end

  # UTS: realtime/integration/RTP2/sync-multiple-members-1
  it 'RTP2 - Presence SYNC with multiple members' do
    channel_name = "presence-sync-multi-#{random_id}"
    member_count = 10

    client_a = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)
    client_b = sandbox_realtime_client(api_key, auto_connect: false, use_binary_protocol: false)

    # Connect client A and enter multiple members
    in_background { client_a.connect }
    await_state(client_a.connection, :connected, timeout: 15)

    channel_a = client_a.channels.get(channel_name)
    channel_a.attach

    (0...member_count).each do |i|
      channel_a.presence.enter_client("sync-user-#{i}", "data-#{i}")
    end

    # Now connect client B
    in_background { client_b.connect }
    await_state(client_b.connection, :connected, timeout: 15)

    channel_b = client_b.channels.get(channel_name)
    channel_b.attach

    # presence.get() waits for SYNC to complete
    members = channel_b.presence.get

    expect(members.length).to eq(member_count)

    (0...member_count).each do |i|
      member = members.find { |m| m.client_id == "sync-user-#{i}" }
      expect(member).not_to be_nil
      expect(member.data).to eq("data-#{i}")
    end

    close_client(client_a)
    close_client(client_b)
  end
end
