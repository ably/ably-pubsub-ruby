# frozen_string_literal: true

# Derived from uts/realtime/integration/channel_history_test.md in ably/specification.
#
# Spec points: RTL10d

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/integration/channel_history' do
  let(:api_key) { sandbox.key_str }

  with_protocol_variants do
    # UTS: realtime/integration/RTL10d/history-cross-client-0
    it 'RTL10d - History contains messages published by another client' do
      channel_name = "history-RTL10d-#{random_id}"

      publisher = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)
      subscriber = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)

      in_background { publisher.connect }
      in_background { subscriber.connect }

      await_state(publisher.connection, :connected, timeout: 10)
      await_state(subscriber.connection, :connected, timeout: 10)

      pub_channel = publisher.channels.get(channel_name)
      sub_channel = subscriber.channels.get(channel_name)

      pub_channel.attach
      sub_channel.attach

      pub_channel.publish('event1', 'data1')
      pub_channel.publish('event2', 'data2')
      pub_channel.publish('event3', 'data3')

      history = poll_until('3 messages in history', interval: 0.5, timeout: 10) do
        result = sub_channel.history
        result.items.length == 3 ? result : nil
      end

      expect(history.items.length).to eq(3)

      # Default order is backwards (newest first)
      expect(history.items[0].name).to eq('event3')
      expect(history.items[0].data).to eq('data3')

      expect(history.items[1].name).to eq('event2')
      expect(history.items[1].data).to eq('data2')

      expect(history.items[2].name).to eq('event1')
      expect(history.items[2].data).to eq('data1')
    ensure
      # AFTER TEST
      in_background { publisher.close } if publisher
      in_background { subscriber.close } if subscriber
    end
  end
end
