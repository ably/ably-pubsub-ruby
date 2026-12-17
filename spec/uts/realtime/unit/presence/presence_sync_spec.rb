# frozen_string_literal: true

# Derived from uts/realtime/unit/presence/presence_sync.md in ably/specification.
#
# Spec points: RTP18, RTP18a, RTP18b, RTP18c, RTP19, RTP19a
#
# NOTE: these are white-box tests of the internal presence map, whose API isn't designed
# yet. They assume the shape set out in presence_map_spec.rb:
# Ably::PubSub::Realtime::Presence::MembersMap.new, with put, remove, get(member_key),
# values, clear, start_sync, end_sync (returning the synthesized LEAVEs) and
# sync_in_progress?.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/presence/presence_sync' do
  # The specification's PresenceMessage(...): attributes are the model's, in snake_case.
  def presence_message(**attributes)
    Ably::Models::PresenceMessage.new(attributes)
  end

  def new_presence_map
    Ably::PubSub::Realtime::Presence::MembersMap.new
  end

  # UTS: realtime/unit/RTP18a/startsync-sets-flag-0
  it 'RTP18a - startSync sets isSyncInProgress' do
    map = new_presence_map

    expect(map.sync_in_progress?).to be(false)

    map.start_sync

    expect(map.sync_in_progress?).to be(true)
  end

  # UTS: realtime/unit/RTP18b/endsync-clears-flag-0
  it 'RTP18b - endSync clears isSyncInProgress' do
    map = new_presence_map

    map.start_sync
    expect(map.sync_in_progress?).to be(true)

    map.end_sync

    expect(map.sync_in_progress?).to be(false)
  end

  # UTS: realtime/unit/RTP19/stale-members-leave-after-sync-0
  it 'RTP19 - Stale members get LEAVE events after sync' do
    map = new_presence_map

    # Pre-populate with two members
    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100))

    expect(map.values.length).to eq(2)

    # Start sync — only alice appears in the sync data
    map.start_sync
    map.put(presence_message(action: :present, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 200))

    # End sync — bob was not updated, gets removed
    leave_events = map.end_sync

    # Bob gets a synthesized LEAVE
    expect(leave_events.length).to eq(1)
    expect(leave_events[0].client_id).to eq('bob')
    expect(leave_events[0].action).to eq(:leave)

    # Only alice remains
    expect(map.values.length).to eq(1)
    expect(map.get('c1:alice')).not_to be_nil
    expect(map.get('c2:bob')).to be_nil
  end

  # UTS: realtime/unit/RTP19/synth-leave-null-id-timestamp-1
  it 'RTP19 - Synthesized LEAVE has id=null and current timestamp' do
    map = new_presence_map

    map.put(presence_message(
      action: :enter,
      client_id: 'bob',
      connection_id: 'c2',
      id: 'c2:0:0',
      timestamp: 100,
      data: 'bob-data'
    ))

    before_time = now_ms

    map.start_sync
    # No messages for bob during sync
    leave_events = map.end_sync

    after_time = now_ms

    expect(leave_events.length).to eq(1)

    leave = leave_events[0]
    expect(leave.action).to eq(:leave)
    expect(leave.client_id).to eq('bob')
    expect(leave.connection_id).to eq('c2')
    expect(leave.data).to eq('bob-data') # Original attributes preserved
    expect(leave.id).to be_nil # RTP19: id set to null
    expect(as_ms(leave.timestamp)).to be >= before_time # RTP19: timestamp set to current time
    expect(as_ms(leave.timestamp)).to be <= after_time
  end

  # UTS: realtime/unit/RTP19/updated-members-survive-sync-2
  it 'RTP19 - Members updated during sync survive' do
    map = new_presence_map

    # Pre-populate with three members
    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'carol', connection_id: 'c3', id: 'c3:0:0', timestamp: 100))

    map.start_sync

    # Alice arrives via SYNC (PRESENT action)
    map.put(presence_message(action: :present, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 200))

    # Bob arrives via PRESENCE during sync (UPDATE action)
    map.put(presence_message(action: :update, client_id: 'bob', connection_id: 'c2', id: 'c2:1:0', timestamp: 200,
                             data: 'new-data'))

    # Carol does NOT appear during sync

    leave_events = map.end_sync

    # Only carol is stale
    expect(leave_events.length).to eq(1)
    expect(leave_events[0].client_id).to eq('carol')

    # Alice and bob survive
    expect(map.values.length).to eq(2)
    expect(map.get('c1:alice')).not_to be_nil
    expect(map.get('c2:bob')).not_to be_nil
    expect(map.get('c2:bob').data).to eq('new-data')
  end

  # UTS: realtime/unit/RTP18a/new-sync-discards-previous-1
  it 'RTP18a - New sync discards previous in-flight sync' do
    map = new_presence_map

    # Pre-populate
    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100))

    # First sync starts — only alice appears
    map.start_sync
    map.put(presence_message(action: :present, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 200))

    # Before first sync ends, a NEW sync starts (new sequence identifier)
    # This discards the previous sync, including the record that alice was seen in it:
    # both alice and bob are residual again
    map.start_sync

    # In the new sync, only bob appears. Alice, seen only in the discarded sync, does not
    map.put(presence_message(action: :present, client_id: 'bob', connection_id: 'c2', id: 'c2:1:0', timestamp: 300))

    leave_events = map.end_sync

    # Alice was not seen in the new sync, so she is stale. An SDK that carries the first
    # sync over instead of discarding it remembers seeing alice, emits no LEAVE and keeps
    # both members, so these assertions tell the two apart
    expect(leave_events.length).to eq(1)
    expect(leave_events[0].client_id).to eq('alice')
    expect(leave_events[0].action).to eq(:leave)

    expect(map.values.length).to eq(1)
    expect(map.get('c1:alice')).to be_nil
    expect(map.get('c2:bob')).not_to be_nil
  end

  # UTS: realtime/unit/RTP18c/single-message-sync-0
  it 'RTP18c - Single-message sync (no channelSerial)' do
    map = new_presence_map

    # Pre-populate with alice and bob
    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100))

    # Single-message sync: start, put one member, end immediately
    map.start_sync
    map.put(presence_message(action: :present, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 200))
    leave_events = map.end_sync

    # Bob was not in the sync — gets LEAVE
    expect(leave_events.length).to eq(1)
    expect(leave_events[0].client_id).to eq('bob')
    expect(leave_events[0].action).to eq(:leave)

    expect(map.values.length).to eq(1)
    expect(map.get('c1:alice')).not_to be_nil
    expect(map.sync_in_progress?).to be(false)
  end

  # UTS: realtime/unit/RTP19a/no-has-presence-clears-members-0
  it 'RTP19a - ATTACHED without HAS_PRESENCE clears all members' do
    map = new_presence_map

    # Pre-populate with members
    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100, data: 'a'))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100, data: 'b'))
    map.put(presence_message(action: :enter, client_id: 'carol', connection_id: 'c3', id: 'c3:0:0', timestamp: 100, data: 'c'))

    # No HAS_PRESENCE: immediate sync with no members
    map.start_sync
    leave_events = map.end_sync

    # All members get LEAVE events
    expect(leave_events.length).to eq(3)

    # Verify each leave preserves original attributes
    alice_leave = leave_events.find { |e| e.client_id == 'alice' }
    bob_leave = leave_events.find { |e| e.client_id == 'bob' }
    carol_leave = leave_events.find { |e| e.client_id == 'carol' }

    expect(alice_leave).not_to be_nil
    expect(alice_leave.action).to eq(:leave)
    expect(alice_leave.data).to eq('a')
    expect(alice_leave.id).to be_nil

    expect(bob_leave).not_to be_nil
    expect(bob_leave.action).to eq(:leave)
    expect(bob_leave.data).to eq('b')
    expect(bob_leave.id).to be_nil

    expect(carol_leave).not_to be_nil
    expect(carol_leave.action).to eq(:leave)
    expect(carol_leave.data).to eq('c')
    expect(carol_leave.id).to be_nil

    # Map is empty
    expect(map.values.length).to eq(0)
  end

  # UTS: realtime/unit/RTP2h2a/leave-during-sync-absent-cleanup-0
  it 'RTP2h2a - LEAVE during sync stored as ABSENT (in sync context)' do
    map = new_presence_map

    # Pre-populate
    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100))

    map.start_sync

    # Alice appears in sync
    map.put(presence_message(action: :present, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 200))

    # Bob sends LEAVE during sync — stored as ABSENT, not emitted yet
    leave_result = map.remove(presence_message(action: :leave, client_id: 'bob', connection_id: 'c2', id: 'c2:1:0',
                                               timestamp: 200))

    # Verify bob is ABSENT but still in map
    expect(leave_result).to be_nil
    expect(map.get('c2:bob')).not_to be_nil
    expect(map.get('c2:bob').action).to eq(:absent)

    # End sync
    leave_events = map.end_sync

    # Bob's ABSENT entry is cleaned up on endSync (RTP2h2b) — no synthesized
    # LEAVE event is emitted for bob because he was explicitly marked ABSENT
    # via a LEAVE message (not stale-by-absence-from-sync). ABSENT members
    # are simply deleted on endSync without generating LEAVE events.
    # Synthesized LEAVE events (RTP19) are only for PRESENT members that
    # were not updated during sync (residuals).
    expect(leave_events.length).to eq(0)
    expect(map.get('c2:bob')).to be_nil

    # Alice survives
    expect(map.values.length).to eq(1)
    expect(map.get('c1:alice')).not_to be_nil
  end

  # UTS: realtime/unit/RTP19/empty-map-sync-no-leaves-3
  it 'RTP19 - Empty map sync produces no leave events' do
    map = new_presence_map

    map.start_sync
    map.put(presence_message(action: :present, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))
    leave_events = map.end_sync

    expect(leave_events.length).to eq(0)
    expect(map.values.length).to eq(1)
    expect(map.get('c1:alice')).not_to be_nil
  end

  # UTS: realtime/unit/RTP18/endsync-without-startsync-noop-0
  it 'RTP18 - endSync without startSync is a no-op' do
    map = new_presence_map

    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))

    # endSync without startSync
    leave_events = map.end_sync

    expect(leave_events.length).to eq(0)
    expect(map.values.length).to eq(1)
    expect(map.get('c1:alice')).not_to be_nil
    expect(map.sync_in_progress?).to be(false)
  end

  # UTS: realtime/unit/RTP19/stale-sync-removes-from-residuals-4
  it 'RTP19 - Stale SYNC message still removes member from residuals' do
    map = new_presence_map

    # Pre-populate with a member via ENTER
    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:5:0', timestamp: 500,
                             data: 'original'))

    # Start sync
    map.start_sync

    # SYNC message arrives with OLDER id (stale — same connectionId, lower msgSerial)
    result = map.put(presence_message(action: :present, client_id: 'alice', connection_id: 'c1', id: 'c1:3:0', timestamp: 300,
                                      data: 'stale'))

    leave_events = map.end_sync

    # The stale put was rejected (returns null)
    expect(result).to be_nil

    # But alice must NOT be evicted — she was "seen" during sync
    expect(leave_events.length).to eq(0)
    expect(map.values.length).to eq(1)
    expect(map.get('c1:alice')).not_to be_nil

    # Original data is preserved (stale message did not overwrite)
    expect(map.get('c1:alice').data).to eq('original')
  end

  # UTS: realtime/unit/RTP19/presence-echoes-then-sync-preserves-5
  it 'RTP19 - PRESENCE echoes followed by SYNC preserves all members' do
    map = new_presence_map

    # Simulate server echoing PRESENCE events for 3 members
    map.put(presence_message(action: :enter, client_id: 'user-0', connection_id: 'c1', id: 'c1:0:0', timestamp: 100,
                             data: 'data-0'))
    map.put(presence_message(action: :enter, client_id: 'user-1', connection_id: 'c1', id: 'c1:1:0', timestamp: 100,
                             data: 'data-1'))
    map.put(presence_message(action: :enter, client_id: 'user-2', connection_id: 'c1', id: 'c1:2:0', timestamp: 100,
                             data: 'data-2'))

    expect(map.values.length).to eq(3)

    # Server starts SYNC — members already exist from PRESENCE echoes
    map.start_sync

    # SYNC messages arrive with the SAME ids as the PRESENCE echoes (stale)
    map.put(presence_message(action: :present, client_id: 'user-0', connection_id: 'c1', id: 'c1:0:0', timestamp: 100,
                             data: 'data-0'))
    map.put(presence_message(action: :present, client_id: 'user-1', connection_id: 'c1', id: 'c1:1:0', timestamp: 100,
                             data: 'data-1'))
    map.put(presence_message(action: :present, client_id: 'user-2', connection_id: 'c1', id: 'c1:2:0', timestamp: 100,
                             data: 'data-2'))

    leave_events = map.end_sync

    # No members evicted — all were seen during sync despite stale ids
    expect(leave_events.length).to eq(0)
    expect(map.values.length).to eq(3)

    (0..2).each do |i|
      member = map.get("c1:user-#{i}")
      expect(member).not_to be_nil
      expect(member.data).to eq("data-#{i}")
    end
  end

  # UTS: realtime/unit/RTP19/new-member-during-sync-survives-6
  it 'RTP19 - New member added during sync is not stale' do
    map = new_presence_map

    # Pre-populate with alice only
    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))

    map.start_sync

    # Alice appears in sync
    map.put(presence_message(action: :present, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 200))

    # Bob is NEW — entered via PRESENCE message during sync (not from SYNC data)
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 200))

    leave_events = map.end_sync

    # No leave events — both alice and bob are current
    expect(leave_events.length).to eq(0)
    expect(map.values.length).to eq(2)
    expect(map.get('c1:alice')).not_to be_nil
    expect(map.get('c2:bob')).not_to be_nil
  end
end
