# frozen_string_literal: true

# Derived from uts/rest/integration/history.md in ably/specification.
#
# Spec points: RSL2a, RSL2b, RSL2b1, RSL2b2, RSL2b3

require 'uts/uts_helper'

RSpec.describe 'UTS rest/integration/history' do
  with_protocol_variants do
    # UTS: rest/integration/RSL2a/history-returns-messages-0
    it 'RSL2a - History returns published messages' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get("history-test-RSL2a-#{random_id}")

      channel.publish('event1', 'data1')
      channel.publish('event2', 'data2')
      channel.publish('event3', { 'key' => 'value' })

      history = poll_until('3 messages in history', interval: 0.5, timeout: 10) do
        result = channel.history
        result.items.length == 3 ? result : nil
      end

      expect(history.items.length).to eq(3)

      expect(history.items[0].name).to eq('event3')
      expect(history.items[0].data).to eq({ 'key' => 'value' })

      expect(history.items[1].name).to eq('event2')
      expect(history.items[1].data).to eq('data2')

      expect(history.items[2].name).to eq('event1')
      expect(history.items[2].data).to eq('data1')

      history.items.each { |msg| expect(msg.timestamp).not_to be_nil }
    end

    # UTS: rest/integration/RSL2b1/history-direction-forwards-0
    it 'RSL2b1 - History direction forwards' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get("history-direction-#{random_id}")

      channel.publish('first', '1')
      channel.publish('second', '2')
      channel.publish('third', '3')

      poll_until('3 messages in history', interval: 0.5, timeout: 10) do
        channel.history.items.length == 3
      end

      history = channel.history(direction: 'forwards')

      expect(history.items.length).to eq(3)
      expect(history.items[0].name).to eq('first')
      expect(history.items[1].name).to eq('second')
      expect(history.items[2].name).to eq('third')
    end

    # UTS: rest/integration/RSL2b2/history-limit-parameter-0
    it 'RSL2b2 - History limit parameter' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get("history-limit-#{random_id}")

      (1..10).each { |i| channel.publish("event-#{i}", i.to_s) }

      poll_until('10 messages in history', interval: 0.5, timeout: 10) do
        channel.history.items.length == 10
      end

      history = channel.history(limit: 5)

      expect(history.items.length).to eq(5)
      expect(history.items[0].name).to eq('event-10')
      expect(history.items[4].name).to eq('event-6')
    end

    # UTS: rest/integration/RSL2b3/history-time-range-0
    it 'RSL2b3 - History time range parameters' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get("history-timerange-#{random_id}")

      channel.publish('early1', 'e1')
      channel.publish('early2', 'e2')

      # The specification's WAIT 2ms, to separate the batches' server timestamps.
      sleep 0.002

      channel.publish('late1', 'l1')
      channel.publish('late2', 'l2')

      all_messages = poll_until('4 messages in history', interval: 0.5, timeout: 10) do
        result = channel.history
        result.items.length == 4 ? result.items : nil
      end

      early_timestamps = all_messages.select { |m| m.name.start_with?('early') }.map { |m| as_ms(m.timestamp) }
      late_timestamps = all_messages.select { |m| m.name.start_with?('late') }.map { |m| as_ms(m.timestamp) }

      max_early_ts = early_timestamps.max
      min_late_ts = late_timestamps.min
      time_boundary = ((max_early_ts + min_late_ts) / 2).floor

      early_history = channel.history(start: max_early_ts - 1000, end: time_boundary)
      late_history = channel.history(start: time_boundary + 1, end: min_late_ts + 1000)

      expect(early_history.items.length).to be >= 1
      expect(late_history.items.length).to be >= 1

      expect(early_history.items.any? { |msg| msg.name.start_with?('early') }).to be true
      expect(late_history.items.any? { |msg| msg.name.start_with?('late') }).to be true
    end

    # UTS: rest/integration/RSL2/history-empty-channel-0
    it 'RSL2 - History on channel with no messages' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get("history-empty-#{random_id}")

      history = channel.history

      expect(history.items).to be_a(Array)
      expect(history.items.length).to eq(0)
      expect(history.has_next?).to be false
      expect(history.last?).to be true
    end
  end
end
