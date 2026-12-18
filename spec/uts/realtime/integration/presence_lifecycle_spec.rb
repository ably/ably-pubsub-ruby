# frozen_string_literal: true

# Derived from uts/realtime/integration/presence_lifecycle_test.md in ably/specification.
#
# Spec points: RTP4, RTP6, RTP8, RTP9, RTP10, RTP11a

require 'uts/uts_helper'
require 'set'

# An AWAIT_STATE the specification leaves unbounded waits 15 s, the integration-testing.md
# bound for connection waits.
RSpec.describe 'UTS realtime/integration/presence_lifecycle' do
  let(:api_key) { sandbox.key_str }

  with_protocol_variants do
    # UTS: realtime/integration/RTP4/bulk-enter-observed-0
    it 'RTP4, RTP6, RTP11a - Bulk enterClient observed on different connection' do
      channel_name = "presence-bulk-#{random_id}"
      # The spec point says 250; the specification uses 50 as a practical test size.
      member_count = 50

      client_a = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)
      client_b = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)

      # Connect both clients
      in_background { client_a.connect }
      await_state(client_a.connection, :connected, timeout: 15)

      in_background { client_b.connect }
      await_state(client_b.connection, :connected, timeout: 15)

      # Attach both to the channel
      channel_a = client_a.channels.get(channel_name)
      channel_b = client_b.channels.get(channel_name)
      channel_b.attach

      # Subscribe on client B before client A enters. Members are counted by clientId from
      # both ENTER and PRESENT events, because a member can reach client B as PRESENT rather
      # than ENTER (a SYNC following a HAS_PRESENCE ATTACHED, or a re-sync after a dropped
      # connection). An ENTER-only count would undercount forever.
      entered_client_ids = Set.new
      channel_b.presence.subscribe(:enter, :present) do |event|
        entered_client_ids.add(event.client_id)
      end

      # Attach client A (after B is attached and subscribed)
      channel_a.attach

      # Client A enters members in parallel
      futures = []
      (0...member_count).each do |i|
        futures << in_background { channel_a.presence.enter_client("user-#{i}", "data-#{i}") }
      end
      futures.each(&:value)

      # Wait for client B to observe all members entering
      poll_until('client B to observe every member', interval: 0.2, timeout: 15) do
        entered_client_ids.size >= member_count
      end

      # Client B gets all members
      members = channel_b.presence.get

      # Client B observed every member entering via subscribe
      expect(entered_client_ids.size).to eq(member_count)

      # All members present via get()
      expect(members.length).to eq(member_count)

      # Verify each member has correct clientId and data
      (0...member_count).each do |i|
        member = members.find { |m| m.client_id == "user-#{i}" }
        expect(member).not_to be_nil
        expect(member.data).to eq("data-#{i}")
      end

      client_a.close
      client_b.close
    end

    # UTS: realtime/integration/RTP8/enter-update-leave-lifecycle-0
    it 'RTP8, RTP9, RTP10 - Enter, update, leave lifecycle' do
      channel_name = "presence-lifecycle-#{random_id}"

      client_a = sandbox_realtime_client(api_key, client_id: 'lifecycle-client', use_binary_protocol: use_binary_protocol)
      client_b = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)

      # Connect and attach both clients
      in_background { client_a.connect }
      await_state(client_a.connection, :connected, timeout: 15)
      in_background { client_b.connect }
      await_state(client_b.connection, :connected, timeout: 15)

      channel_a = client_a.channels.get(channel_name)
      channel_b = client_b.channels.get(channel_name)
      channel_b.attach

      # Collect all presence events on client B
      all_events = []
      channel_b.presence.subscribe do |event|
        all_events << event
      end

      # Client B's ATTACHED may carry HAS_PRESENCE even though the channel is empty, with a
      # SYNC following it (RTP1). Wait for that SYNC to complete (RTP11c1) before client A
      # attaches, so that client A's enter reaches client B live as an ENTER rather than
      # inside the SYNC as a PRESENT.
      channel_b.presence.get

      channel_a.attach

      # --- Phase 1: Enter ---
      channel_a.presence.enter('hello')

      # Wait for ENTER event on client B
      poll_until('the ENTER event', interval: 0.2, timeout: 10) { all_events.length >= 1 }

      # Verify member is present via get()
      members_after_enter = channel_b.presence.get
      expect(members_after_enter.length).to eq(1)
      expect(members_after_enter[0].client_id).to eq('lifecycle-client')
      expect(members_after_enter[0].data).to eq('hello')

      # --- Phase 2: Update ---
      channel_a.presence.update('world')

      # Wait for UPDATE event on client B
      poll_until('the UPDATE event', interval: 0.2, timeout: 10) { all_events.length >= 2 }

      # Verify member data updated via get()
      members_after_update = channel_b.presence.get
      expect(members_after_update.length).to eq(1)
      expect(members_after_update[0].data).to eq('world')

      # --- Phase 3: Leave ---
      channel_a.presence.leave('goodbye')

      # Wait for LEAVE event on client B
      poll_until('the LEAVE event', interval: 0.2, timeout: 10) { all_events.length >= 3 }

      # Verify member is gone via get()
      members_after_leave = channel_b.presence.get
      expect(members_after_leave.length).to eq(0)

      # Verify the sequence of events
      expect(all_events.length).to be >= 3

      enter_event = all_events[0]
      expect(enter_event.action).to eq(:enter)
      expect(enter_event.client_id).to eq('lifecycle-client')
      expect(enter_event.data).to eq('hello')

      update_event = all_events[1]
      expect(update_event.action).to eq(:update)
      expect(update_event.client_id).to eq('lifecycle-client')
      expect(update_event.data).to eq('world')

      leave_event = all_events[2]
      expect(leave_event.action).to eq(:leave)
      expect(leave_event.client_id).to eq('lifecycle-client')
      expect(leave_event.data).to eq('goodbye')

      client_a.close
      client_b.close
    end
  end
end
