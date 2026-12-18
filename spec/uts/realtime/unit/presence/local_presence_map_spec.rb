# frozen_string_literal: true

# Derived from uts/realtime/unit/presence/local_presence_map.md in ably/specification.
#
# Spec points: RTP17, RTP17b, RTP17h
#
# NOTE: these are white-box tests of an internal class whose API isn't designed yet. 2.x keeps
# the RTP17 members in a Hash inside Ably::PubSub::Realtime::Presence::MembersMap
# (#local_members). These tests assume a class of its own beside it, with this shape:
#
#   map = Ably::PubSub::Realtime::Presence::LocalMembersMap.new
#   map.put(message)       # applies ENTER, UPDATE or PRESENT, with the RTP2a newness check
#   map.remove(message)    # => true if applied, false if a synthesized LEAVE (ignored)
#   map.get(client_id)     # => the stored PresenceMessage (action PRESENT), or nil
#   map.values             # => Array of the stored members
#   map.clear
#
# It is keyed by client_id only (RTP17h). Messages are Ably::Models::PresenceMessage.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/presence/local_presence_map' do
  # The specification's PresenceMessage(...): attributes are the model's, in snake_case.
  def presence_message(**attributes)
    Ably::Models::PresenceMessage.new(attributes)
  end

  def new_local_presence_map
    Ably::PubSub::Realtime::Presence::LocalMembersMap.new
  end

  # UTS: realtime/unit/RTP17h/keyed-by-clientid-0
  it 'RTP17h - Keyed by clientId, not memberKey' do
    map = new_local_presence_map

    msg1 = presence_message(
      action: :enter,
      client_id: 'user-1',
      connection_id: 'conn-A',
      id: 'conn-A:0:0',
      timestamp: 1000,
      data: 'first'
    )
    msg2 = presence_message(
      action: :enter,
      client_id: 'user-1',
      connection_id: 'conn-B',
      id: 'conn-B:0:0',
      timestamp: 2000,
      data: 'second'
    )

    map.put(msg1)
    map.put(msg2)

    # Only one entry — keyed by clientId, second put overwrites the first
    expect(map.values.length).to eq(1)
    expect(map.get('user-1')).not_to be_nil
    expect(map.get('user-1').data).to eq('second')
    expect(map.get('user-1').connection_id).to eq('conn-B')
  end

  # UTS: realtime/unit/RTP17b/enter-adds-to-map-0
  it 'RTP17b - ENTER adds to map' do
    map = new_local_presence_map

    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000,
      data: 'hello'
    ))

    expect(map.get('client-1')).not_to be_nil
    expect(map.get('client-1').action).to eq(:present) # RTP2d2: stored action is always PRESENT
    expect(map.get('client-1').data).to eq('hello')
    expect(map.values.length).to eq(1)
  end

  # UTS: realtime/unit/RTP17b/update-adds-to-map-1
  it 'RTP17b - UPDATE with no prior entry adds to map' do
    map = new_local_presence_map

    map.put(presence_message(
      action: :update,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000,
      data: 'from-update'
    ))

    expect(map.get('client-1')).not_to be_nil
    expect(map.get('client-1').action).to eq(:present) # RTP2d2: stored action is always PRESENT
    expect(map.get('client-1').data).to eq('from-update')
    expect(map.values.length).to eq(1)
  end

  # UTS: realtime/unit/RTP17b/enter-overwrites-enter-2
  it 'RTP17b - ENTER after ENTER overwrites' do
    map = new_local_presence_map

    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000,
      data: 'first'
    ))

    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:1:0',
      timestamp: 2000,
      data: 'second'
    ))

    expect(map.values.length).to eq(1)
    expect(map.get('client-1').action).to eq(:present) # RTP2d2: stored action is always PRESENT
    expect(map.get('client-1').data).to eq('second')
  end

  # UTS: realtime/unit/RTP17b/update-overwrites-enter-3
  it 'RTP17b - UPDATE after ENTER overwrites' do
    map = new_local_presence_map

    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000,
      data: 'initial'
    ))

    map.put(presence_message(
      action: :update,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:1:0',
      timestamp: 2000,
      data: 'updated'
    ))

    expect(map.values.length).to eq(1)
    expect(map.get('client-1').action).to eq(:present) # RTP2d2: stored action is always PRESENT
    expect(map.get('client-1').data).to eq('updated')
  end

  # UTS: realtime/unit/RTP17b/present-adds-to-map-4
  it 'RTP17b - PRESENT adds to map' do
    map = new_local_presence_map

    map.put(presence_message(
      action: :present,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000,
      data: 'present'
    ))

    expect(map.get('client-1')).not_to be_nil
    expect(map.get('client-1').action).to eq(:present)
    expect(map.get('client-1').data).to eq('present')
  end

  # UTS: realtime/unit/RTP17b/non-synthesized-leave-removes-5
  it 'RTP17b - Non-synthesized LEAVE removes from map' do
    map = new_local_presence_map

    # Add member
    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000
    ))

    expect(map.get('client-1')).not_to be_nil

    # Non-synthesized LEAVE: connectionId "conn-1" IS an initial substring of id "conn-1:1:0"
    result = map.remove(presence_message(
      action: :leave,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:1:0',
      timestamp: 2000
    ))

    expect(result).to be(true)
    expect(map.get('client-1')).to be_nil
    expect(map.values.length).to eq(0)
  end

  # UTS: realtime/unit/RTP17b/synthesized-leave-ignored-6
  it 'RTP17b - Synthesized LEAVE is ignored' do
    # NOTE: the specification lets the synthesized-LEAVE check live in the map or in its
    # caller. This test asserts that remove returns false, so it assumes the map does it.
    map = new_local_presence_map

    # Add member
    map.put(presence_message(
      action: :enter,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'conn-1:0:0',
      timestamp: 1000,
      data: 'entered'
    ))

    # Synthesized LEAVE: connectionId "conn-1" is NOT an initial substring of id "synthesized-leave-id"
    result = map.remove(presence_message(
      action: :leave,
      client_id: 'client-1',
      connection_id: 'conn-1',
      id: 'synthesized-leave-id',
      timestamp: 2000
    ))

    # remove returns false — synthesized leave was ignored
    expect(result).to be(false)

    # Member is still present
    expect(map.get('client-1')).not_to be_nil
    expect(map.get('client-1').data).to eq('entered')
    expect(map.values.length).to eq(1)
  end

  # UTS: realtime/unit/RTP17/multiple-clientids-coexist-0
  it 'RTP17 - Multiple clientIds coexist' do
    map = new_local_presence_map

    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'conn-1', id: 'conn-1:0:0', timestamp: 100,
                             data: 'alice-data'))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'conn-1', id: 'conn-1:0:1', timestamp: 100,
                             data: 'bob-data'))
    map.put(presence_message(action: :enter, client_id: 'carol', connection_id: 'conn-1', id: 'conn-1:0:2', timestamp: 100,
                             data: 'carol-data'))

    expect(map.values.length).to eq(3)
    expect(map.get('alice')).not_to be_nil
    expect(map.get('bob')).not_to be_nil
    expect(map.get('carol')).not_to be_nil
    expect(map.get('alice').data).to eq('alice-data')
    expect(map.get('bob').data).to eq('bob-data')
    expect(map.get('carol').data).to eq('carol-data')
  end

  # UTS: realtime/unit/RTP17/remove-one-of-multiple-1
  it 'RTP17 - Remove one of multiple members' do
    map = new_local_presence_map

    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'conn-1', id: 'conn-1:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'conn-1', id: 'conn-1:0:1', timestamp: 100))

    map.remove(presence_message(action: :leave, client_id: 'alice', connection_id: 'conn-1', id: 'conn-1:1:0', timestamp: 200))

    expect(map.get('alice')).to be_nil
    expect(map.get('bob')).not_to be_nil
    expect(map.values.length).to eq(1)
  end

  # UTS: realtime/unit/RTP17/clear-resets-state-2
  it 'RTP17 - clear() resets all state' do
    map = new_local_presence_map

    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'conn-1', id: 'conn-1:0:0', timestamp: 100))
    map.put(presence_message(action: :enter, client_id: 'bob', connection_id: 'conn-1', id: 'conn-1:0:1', timestamp: 100))

    expect(map.values.length).to eq(2)

    map.clear

    expect(map.values.length).to eq(0)
    expect(map.get('alice')).to be_nil
    expect(map.get('bob')).to be_nil
  end

  # UTS: realtime/unit/RTP17/get-null-unknown-clientid-3
  it 'RTP17 - Get returns null for unknown clientId' do
    map = new_local_presence_map

    result = map.get('nonexistent')

    expect(result).to be_nil
  end

  # UTS: realtime/unit/RTP17/remove-unknown-noop-4
  it 'RTP17 - Remove for unknown clientId is a no-op' do
    map = new_local_presence_map

    map.put(presence_message(action: :enter, client_id: 'alice', connection_id: 'conn-1', id: 'conn-1:0:0', timestamp: 100))

    # Remove a clientId that was never added (non-synthesized leave)
    map.remove(presence_message(action: :leave, client_id: 'nonexistent', connection_id: 'conn-1', id: 'conn-1:1:0',
                                timestamp: 200))

    # Original member is unaffected
    expect(map.get('alice')).not_to be_nil
    expect(map.values.length).to eq(1)
  end
end
