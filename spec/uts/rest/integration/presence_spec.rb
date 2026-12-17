# frozen_string_literal: true

# Derived from uts/rest/integration/presence.md in ably/specification.
#
# Spec points: RSP1, RSP3, RSP3a, RSP4, RSP4b, RSP5

require 'uts/uts_helper'
require 'base64'

RSpec.describe 'UTS rest/integration/presence' do
  let(:fixture_channel) { 'persisted:presence_fixtures' }

  def presence_history_count_at_least(channel, count)
    poll_until("#{count} presence events in history", interval: 0.5, timeout: 10) do
      result = channel.presence.history
      result.items.length >= count ? result : nil
    end
  end

  with_protocol_variants do
    # UTS: rest/integration/RSP1/access-presence-from-channel-0
    it 'RSP1 - Access presence from channel' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get(fixture_channel)

      presence = channel.presence

      expect(presence).not_to be_nil
      expect(presence).to be_a(Ably::PubSub::Http::Presence)
    end

    # UTS: rest/integration/RSP3/get-presence-members-0
    it 'RSP3 - Get presence members from fixture channel' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get(fixture_channel)

      result = channel.presence.get

      expect(result).to be_a(Ably::Models::PaginatedResult)
      expect(result.items.length).to be >= 5

      client_ids = result.items.map(&:client_id)
      expect(client_ids).to include('client_bool')
      expect(client_ids).to include('client_string')
      expect(client_ids).to include('client_json')
    end

    # UTS: rest/integration/RSP3/presence-message-fields-1
    it 'RSP3 - Get returns PresenceMessage with correct fields' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get(fixture_channel)

      result = channel.presence.get

      member = result.items.find { |msg| msg.client_id == 'client_string' }
      expect(member).not_to be_nil
      expect(member).to be_a(Ably::Models::PresenceMessage)
      expect(member.action).to eq(Ably::Models::PresenceMessage::ACTION.Present)
      expect(member.client_id).to eq('client_string')
      expect(member.data).to eq('This is a string clientData payload')
      expect(member.connection_id).not_to be_nil
    end

    # UTS: rest/integration/RSP3a1/get-with-limit-0
    it 'RSP3a1 - Get with limit parameter' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get(fixture_channel)

      result = channel.presence.get(limit: 2)

      expect(result.items.length).to be <= 2
      expect(result.items.length).to eq(2) if result.has_next?
    end

    # UTS: rest/integration/RSP3a2/get-with-clientid-filter-0
    it 'RSP3a2 - Get with clientId filter' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get(fixture_channel)

      result = channel.presence.get(client_id: 'client_json')

      expect(result.items.length).to eq(1)
      expect(result.items[0].client_id).to eq('client_json')
      expect(result.items[0].data).to be_a(String)
      expect(result.items[0].data).to eq('{ "test": "This is a JSONObject clientData payload"}')
    end

    # UTS: rest/integration/RSP3/get-empty-channel-2
    it 'RSP3 - Get on channel with no presence' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get("presence-empty-#{random_id}")

      result = channel.presence.get

      expect(result.items).to be_a(Array)
      expect(result.items.length).to eq(0)
      expect(result.has_next?).to be false
    end

    # UTS: rest/integration/RSP4/history-returns-events-0
    it 'RSP4 - History returns presence events' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel_name = "presence-history-#{random_id}"

      realtime = sandbox_realtime_client(sandbox.key_str, client_id: 'test-client', use_binary_protocol: use_binary_protocol)
      realtime_channel = realtime.channels.get(channel_name)
      realtime_channel.presence.enter('entered')
      realtime_channel.presence.update('updated')
      realtime_channel.presence.leave('left')
      realtime.close

      rest_channel = client.channels.get(channel_name)
      history = presence_history_count_at_least(rest_channel, 3)

      expect(history.items.length).to be >= 3

      actions = history.items.map(&:action)
      expect(actions).to include(Ably::Models::PresenceMessage::ACTION.Enter)
      expect(actions).to include(Ably::Models::PresenceMessage::ACTION.Update)
      expect(actions).to include(Ably::Models::PresenceMessage::ACTION.Leave)
    end

    # UTS: rest/integration/RSP4b1/history-time-range-0
    it 'RSP4b1 - History with start/end time range' do
      client = sandbox_rest_client(sandbox.key_str, client_id: 'test-client', use_binary_protocol: use_binary_protocol)
      channel_name = "presence-history-time-#{random_id}"

      time_before = as_ms(Time.now)

      realtime = sandbox_realtime_client(sandbox.key_str, client_id: 'time-test-client', use_binary_protocol: use_binary_protocol)
      realtime_channel = realtime.channels.get(channel_name)
      realtime_channel.presence.enter('test')
      realtime_channel.presence.leave
      realtime.close

      time_after = as_ms(Time.now)

      rest_channel = client.channels.get(channel_name)
      presence_history_count_at_least(rest_channel, 2)

      history = rest_channel.presence.history(start: time_before, end: time_after)

      expect(history.items.length).to be >= 2
    end

    # UTS: rest/integration/RSP4b2/history-direction-forwards-0
    it 'RSP4b2 - History direction forwards' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel_name = "presence-direction-#{random_id}"

      realtime = sandbox_realtime_client(sandbox.key_str, client_id: 'direction-client', use_binary_protocol: use_binary_protocol)
      realtime_channel = realtime.channels.get(channel_name)
      realtime_channel.presence.enter('first')
      realtime_channel.presence.update('second')
      realtime_channel.presence.update('third')
      realtime.close

      rest_channel = client.channels.get(channel_name)
      presence_history_count_at_least(rest_channel, 3)

      history_forwards = rest_channel.presence.history(direction: 'forwards')
      expect(history_forwards.items.length).to be >= 3
      expect(history_forwards.items[0].data).to eq('first')

      history_backwards = rest_channel.presence.history(direction: 'backwards')
      expect(history_backwards.items[0].data).to eq('third')
    end

    # UTS: rest/integration/RSP4b3/history-limit-pagination-0
    it 'RSP4b3 - History with limit and pagination' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel_name = "presence-limit-#{random_id}"

      realtime = sandbox_realtime_client(sandbox.key_str, client_id: 'limit-client', use_binary_protocol: use_binary_protocol)
      realtime_channel = realtime.channels.get(channel_name)
      (1..5).each do |i|
        realtime_channel.presence.update("update-#{i}")
      end
      realtime.close

      rest_channel = client.channels.get(channel_name)
      presence_history_count_at_least(rest_channel, 5)

      page1 = rest_channel.presence.history(limit: 2)
      expect(page1.items.length).to eq(2)
      expect(page1.has_next?).to be true

      page2 = page1.next
      expect(page2).not_to be_nil
      expect(page2.items.length).to be >= 1
    end

    # UTS: rest/integration/RSP5/decode-string-data-0
    it 'RSP5 - String data decoded correctly' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get(fixture_channel)

      result = channel.presence.get(client_id: 'client_string')

      expect(result.items.length).to eq(1)
      expect(result.items[0].data).to be_a(String)
      expect(result.items[0].data).to eq('This is a string clientData payload')
    end

    # UTS: rest/integration/RSP5/decode-json-data-1
    it 'RSP5 - JSON data decoded to object' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get(fixture_channel)

      result = channel.presence.get(client_id: 'client_decoded')

      expect(result.items.length).to eq(1)
      expect(result.items[0].data).to be_a(Hash)
      expect(result.items[0].data['example']['json']).to eq('Object')
    end

    # UTS: rest/integration/RSP5/decode-encrypted-data-2
    it 'RSP5 - Encrypted data decoded with cipher' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      cipher_key = Base64.decode64('WUP6u0K7MXI5Zeo0VppPwg==')
      channel = client.channels.get(fixture_channel, cipher: {
        key: cipher_key,
        algorithm: 'aes',
        mode: 'cbc',
        key_length: 128
      })

      result = channel.presence.get(client_id: 'client_encoded')

      expect(result.items.length).to eq(1)
      expect(result.items[0].data).not_to be_nil
    end

    # UTS: rest/integration/RSP5/decode-history-messages-3
    it 'RSP5 - History messages also decoded' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel_name = "presence-decode-history-#{random_id}"

      realtime = sandbox_realtime_client(sandbox.key_str, client_id: 'decode-client', use_binary_protocol: use_binary_protocol)
      json_data = { 'key' => 'value', 'number' => 123 }
      realtime_channel = realtime.channels.get(channel_name)
      realtime_channel.presence.enter(json_data)
      realtime.close

      rest_channel = client.channels.get(channel_name)
      history = presence_history_count_at_least(rest_channel, 1)

      expect(history.items[0].data).to be_a(Hash)
      expect(history.items[0].data['key']).to eq('value')
      expect(history.items[0].data['number']).to eq(123)
    end

    # UTS: rest/integration/RSP3/full-pagination-3
    it 'RSP_Pagination - Full pagination through presence members' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get(fixture_channel)

      page1 = channel.presence.get(limit: 2)
      all_members = []
      all_members.concat(page1.items)
      current_page = page1
      while current_page.has_next?
        current_page = current_page.next
        all_members.concat(current_page.items)
      end

      expect(all_members.length).to be >= 5

      client_ids = all_members.map(&:client_id)
      expect(client_ids.uniq.length).to eq(client_ids.length)
    end

    # UTS: rest/integration/RSP3/invalid-credentials-rejected-4
    it 'RSP_Error - Invalid credentials rejected' do
      client = sandbox_rest_client('invalid.key:secret', use_binary_protocol: use_binary_protocol)

      expect { client.channels.get('test').presence.get }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
        expect(error.status).to eq(401)
        expect(error.code).to be >= 40100
        expect(error.code).to be < 40200
      }
    end

    # UTS: rest/integration/RSP3/subscribe-capability-sufficient-5
    it 'RSP_Error - Insufficient permissions rejected' do
      restricted_key = sandbox.key(3).key_str
      client = sandbox_rest_client(restricted_key, use_binary_protocol: use_binary_protocol)

      result = client.channels.get(fixture_channel).presence.get

      expect(result).not_to be_nil
    end
  end
end
