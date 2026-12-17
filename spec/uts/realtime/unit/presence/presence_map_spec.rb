# frozen_string_literal: true

# Derived from uts/realtime/unit/presence/presence_map.md in ably/specification.
#
# Spec points: RTP2, RTP2a, RTP2b, RTP2b1, RTP2b1a, RTP2b2, RTP2c, RTP2d, RTP2d1, RTP2d2, RTP2h,
# RTP2h1, RTP2h1a, RTP2h1b, RTP2h2, RTP2h2a, RTP2h2b
#
# NOTE: these are white-box tests of an internal class whose API isn't designed yet. They
# assume this shape, named after 2.x's Ably::PubSub::Realtime::Presence::MembersMap but cut
# down to the pure data structure the specification describes (no channel, client or
# events):
#
#   map = Ably::PubSub::Realtime::Presence::MembersMap.new
#   map.put(message)       # => the PresenceMessage to emit, with its original action; nil if stale
#   map.remove(message)    # => the LEAVE to emit, or nil
#   map.get(member_key)    # => the stored PresenceMessage (action PRESENT or ABSENT), or nil
#   map.values             # => Array of the PRESENT members only
#   map.clear
#   map.start_sync
#   map.end_sync           # => Array of the synthesized LEAVE messages
#   map.sync_in_progress?
#
# Messages in and out are Ably::Models::PresenceMessage.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/presence/presence_map' do
  # The specification's PresenceMessage(...): attributes are the model's, in snake_case.
  def presence_message(**attributes)
    Ably::Models::PresenceMessage.new(attributes)
  end

  def new_presence_map
    Ably::PubSub::Realtime::Presence::MembersMap.new
  end

  # UTS: realtime/unit/RTP2/basic-put-and-get-0
  it 'RTP2 - Basic put and get' do
    map = new_presence_map

    msg = presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000
    )
    result = map.put(msg)

    expect(result).not_to be_nil
    expect(map.get('conn-1:client-1')).not_to be_nil
    expect(map.get('conn-1:client-1').client_id).to eq('client-1')
    expect(map.get('conn-1:client-1').connection_id).to eq('conn-1')
  end

  # UTS: realtime/unit/RTP2d2/enter-stored-as-present-0
  it 'RTP2d2 - ENTER stored as PRESENT' do
    map = new_presence_map

    enter_msg = presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000,
      data: 'entered'
    )
    map.put(enter_msg)

    stored = map.get('conn-1:client-1')
    expect(stored).not_to be_nil
    expect(stored.action).to eq(:present) # RTP2d2: stored as PRESENT regardless of original action
    expect(stored.data).to eq('entered')
  end

  # UTS: realtime/unit/RTP2d2/update-stored-as-present-1
  it 'RTP2d2 - UPDATE stored as PRESENT' do
    map = new_presence_map

    # First enter
    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000,
      data: 'initial'
    ))

    # Then update
    map.put(presence_message(
      action: :update,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:1:0',
      timestamp: 2000,
      data: 'updated'
    ))

    stored = map.get('conn-1:client-1')
    expect(stored.action).to eq(:present)
    expect(stored.data).to eq('updated')
  end

  # UTS: realtime/unit/RTP2d2/present-stored-as-present-2
  it 'RTP2d2 - PRESENT stored as PRESENT' do
    map = new_presence_map

    map.put(presence_message(
      action: :present,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000
    ))

    stored = map.get('conn-1:client-1')
    expect(stored).not_to be_nil
    expect(stored.action).to eq(:present)
  end

  # UTS: realtime/unit/RTP2d1/put-returns-original-action-0
  it 'RTP2d1 - put returns message with original action' do
    map = new_presence_map

    emitted_enter = map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000
    ))

    emitted_update = map.put(presence_message(
      action: :update,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:1:0',
      timestamp: 2000,
      data: 'updated'
    ))

    expect(emitted_enter).not_to be_nil
    expect(emitted_enter.action).to eq(:enter) # Original action preserved for emission

    expect(emitted_update).not_to be_nil
    expect(emitted_update.action).to eq(:update) # Original action preserved for emission
  end

  # UTS: realtime/unit/RTP2h1/leave-outside-sync-removes-0
  it 'RTP2h1 - LEAVE outside sync removes member' do
    map = new_presence_map

    # Add a member
    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000
    ))

    # Remove the member
    emitted = map.remove(presence_message(
      action: :leave,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:1:0',
      timestamp: 2000
    ))

    # RTP2h1a: Emit LEAVE to subscribers
    expect(emitted).not_to be_nil
    expect(emitted.action).to eq(:leave)

    # RTP2h1b: Delete from presence map
    expect(map.get('conn-1:client-1')).to be_nil
    expect(map.values.length).to eq(0)
  end

  # UTS: realtime/unit/RTP2h1/leave-nonexistent-returns-null-1
  it 'RTP2h1 - LEAVE for non-existent member returns null' do
    map = new_presence_map

    emitted = map.remove(presence_message(
      action: :leave,
      client_id: 'unknown',
      connection_id: 'conn-x',
      id: 'conn-x:0:0',
      timestamp: 1000
    ))

    expect(emitted).to be_nil
  end

  # UTS: realtime/unit/RTP2h2a/leave-during-sync-stores-absent-0
  it 'RTP2h2a - LEAVE during sync stores as ABSENT' do
    map = new_presence_map

    # Add a member
    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000
    ))

    # Start sync
    map.start_sync

    # LEAVE during sync
    emitted = map.remove(presence_message(
      action: :leave,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:1:0',
      timestamp: 2000
    ))

    # No LEAVE emitted during sync
    expect(emitted).to be_nil

    # Member is stored as ABSENT (not deleted)
    stored = map.get('conn-1:client-1')
    expect(stored).not_to be_nil
    expect(stored.action).to eq(:absent)
  end

  # UTS: realtime/unit/RTP2h2b/absent-deleted-on-endsync-0
  it 'RTP2h2b - ABSENT members deleted on endSync' do
    map = new_presence_map

    # Add two members
    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100))

    # Start sync
    map.start_sync

    # Alice gets updated during sync (still present)
    map.put(presence_message(action: :present, client_id: 'alice', connection_id: 'c1', id: 'c1:1:0', timestamp: 200))

    # Bob sends LEAVE during sync (stored as ABSENT)
    map.remove(presence_message(action: :leave, client_id: 'bob', connection_id: 'c2', id: 'c2:1:0', timestamp: 200))

    # End sync
    _leave_events = map.end_sync

    # Bob's ABSENT entry was deleted
    expect(map.get('c2:bob')).to be_nil

    # Alice remains
    expect(map.get('c1:alice')).not_to be_nil
    expect(map.get('c1:alice').action).to eq(:present)

    expect(map.values.length).to eq(1)
  end

  # UTS: realtime/unit/RTP2b2/newness-by-msgserial-index-0
  it 'RTP2b2 - Newness comparison by id (msgSerial:index)',
     spec_error: 'asserts the stale value "first" after the newer put has replaced it' do
    map = new_presence_map

    # Add initial message with msgSerial=5, index=0
    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:5:0',
      timestamp: 1000,
      data: 'first'
    ))

    # Try to put an older message (msgSerial=3)
    stale_result = map.put(presence_message(
      action: :update,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:3:0',
      timestamp: 2000,
      data: 'stale'
    ))

    # Put a newer message (msgSerial=7)
    newer_result = map.put(presence_message(
      action: :update,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:7:0',
      timestamp: 500,
      data: 'newer'
    ))

    # Stale message rejected (RTP2a)
    expect(stale_result).to be_nil
    expect(map.get('conn-1:client-1').data).to eq('first')

    # Newer message accepted (even though timestamp is older)
    expect(newer_result).not_to be_nil
    expect(map.get('conn-1:client-1').data).to eq('newer')
  end

  # UTS: realtime/unit/RTP2b2/newness-by-index-same-serial-1
  it 'RTP2b2 - Newness comparison by index when msgSerial equal' do
    map = new_presence_map

    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:5:2',
      timestamp: 1000,
      data: 'index-2'
    ))

    # Same msgSerial, lower index — stale
    stale = map.put(presence_message(
      action: :update,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:5:1',
      timestamp: 2000,
      data: 'index-1'
    ))

    # Same msgSerial, higher index — newer
    newer = map.put(presence_message(
      action: :update,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:5:5',
      timestamp: 500,
      data: 'index-5'
    ))

    expect(stale).to be_nil
    expect(newer).not_to be_nil
    expect(map.get('conn-1:client-1').data).to eq('index-5')
  end

  # UTS: realtime/unit/RTP2b1/newness-by-timestamp-0
  it 'RTP2b1 - Newness comparison by timestamp (synthesized leave)' do
    map = new_presence_map

    # Add member with normal id (connectionId is prefix of id)
    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000,
      data: 'entered'
    ))

    # Synthesized leave: id does NOT start with connectionId
    # (server-generated, uses a different id format)
    synth_leave = map.remove(presence_message(
      action: :leave,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'synthesized-leave-id',
      timestamp: 2000
    ))

    # Timestamp 2000 > 1000, so the synthesized leave is newer
    expect(synth_leave).not_to be_nil
    expect(synth_leave.action).to eq(:leave)
    expect(map.get('conn-1:client-1')).to be_nil
  end

  # UTS: realtime/unit/RTP2b1/older-synth-leave-rejected-1
  it 'RTP2b1 - Synthesized leave rejected when older by timestamp' do
    map = new_presence_map

    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 5000,
      data: 'entered'
    ))

    # Synthesized leave with older timestamp
    result = map.remove(presence_message(
      action: :leave,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'synthesized-leave-id',
      timestamp: 3000
    ))

    # Rejected — existing message (timestamp 5000) is newer
    expect(result).to be_nil
    expect(map.get('conn-1:client-1')).not_to be_nil
    expect(map.get('conn-1:client-1').data).to eq('entered')
  end

  # UTS: realtime/unit/RTP2b1a/equal-timestamps-incoming-wins-0
  it 'RTP2b1a - Equal timestamps: incoming message is newer' do
    map = new_presence_map

    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'synthesized-id-1',
      timestamp: 1000,
      data: 'first'
    ))

    # Same timestamp, incoming wins
    result = map.put(presence_message(
      action: :update,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'synthesized-id-2',
      timestamp: 1000,
      data: 'second'
    ))

    expect(result).not_to be_nil
    expect(map.get('conn-1:client-1').data).to eq('second')
  end

  # UTS: realtime/unit/RTP2c/sync-uses-same-newness-0
  it 'RTP2c - SYNC messages use same newness comparison' do
    map = new_presence_map

    map.start_sync

    # First SYNC message
    map.put(presence_message(
      action: :present,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:5:0',
      timestamp: 1000,
      data: 'sync-first'
    ))

    # Second SYNC message with older serial — rejected
    stale = map.put(presence_message(
      action: :present,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:3:0',
      timestamp: 2000,
      data: 'sync-stale'
    ))

    # Third SYNC message with newer serial — accepted
    newer = map.put(presence_message(
      action: :present,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:8:0',
      timestamp: 500,
      data: 'sync-newer'
    ))

    expect(stale).to be_nil
    expect(newer).not_to be_nil
    expect(map.get('conn-1:client-1').data).to eq('sync-newer')
  end

  # UTS: realtime/unit/RTP2/multiple-members-coexist-1
  it 'RTP2 - Multiple members coexist' do
    map = new_presence_map

    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c3', id: 'c3:0:0', timestamp: 100))

    # Three distinct members (alice on c1, bob on c2, alice on c3)
    expect(map.values.length).to eq(3)
    expect(map.get('c1:alice')).not_to be_nil
    expect(map.get('c2:bob')).not_to be_nil
    expect(map.get('c3:alice')).not_to be_nil
  end

  # UTS: realtime/unit/RTP2/values-excludes-absent-2
  it 'RTP2 - values() excludes ABSENT members' do
    map = new_presence_map

    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'c2', id: 'c2:0:0', timestamp: 100))

    # Start sync and mark bob as ABSENT
    map.start_sync
    map.remove(presence_message(action: :leave, client_id: 'bob', connection_id: 'c2', id: 'c2:1:0', timestamp: 200))

    # Bob is stored as ABSENT but excluded from values()
    expect(map.get('c2:bob')).not_to be_nil
    expect(map.get('c2:bob').action).to eq(:absent)

    members = map.values
    expect(members.length).to eq(1)
    expect(members[0].client_id).to eq('alice')
  end

  # UTS: realtime/unit/RTP2/clear-resets-state-3
  it 'RTP2 - clear() resets all state' do
    map = new_presence_map

    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'c1', id: 'c1:0:0', timestamp: 100))
    map.start_sync

    map.clear

    expect(map.values.length).to eq(0)
    expect(map.get('c1:alice')).to be_nil
    expect(map.sync_in_progress?).to be(false)
  end
end
