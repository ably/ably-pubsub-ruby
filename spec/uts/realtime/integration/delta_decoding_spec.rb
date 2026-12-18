# frozen_string_literal: true

# Derived from uts/realtime/integration/delta_decoding_test.md in ably/specification.
#
# Spec points: PC3, PC3a, RTL18, RTL18b, RTL18c, RTL19b, RTL20

require 'uts/uts_helper'
require 'securerandom'

# The vcdiff plugin is the client option plugins: { vcdiff: decoder }, where the decoder
# responds to decode(delta, base) and returns the decoded bytes (VD2a).
#
# These tests need a real vcdiff decoder. ably-ruby 2.x has none (no vcdiff code under
# core/, no vcdiff gem in the Gemfile), so the tests that decode real deltas use the
# harness's UTS::VCDiffDecoder, a counting wrapper around a real decoder that doesn't
# exist yet, and are skipped until it does.
#
# An AWAIT_STATE the specification leaves unbounded waits 15 s, the integration-testing.md
# bound for connection waits.
RSpec.describe 'UTS realtime/integration/delta_decoding' do
  no_real_decoder = 'harness: no real vcdiff decoder (UTS::VCDiffDecoder.new(on_decode:)); ' \
                    'ably-ruby has none and no vcdiff gem is in the Gemfile'

  let(:api_key) { sandbox.key_str }

  # The specification's test_data. The data is similar between messages so that the server
  # generates small vcdiff deltas rather than sending full messages.
  let(:test_data) do
    [
      { 'foo' => 'bar', 'count' => 1, 'status' => 'active' },
      { 'foo' => 'bar', 'count' => 2, 'status' => 'active' },
      { 'foo' => 'bar', 'count' => 2, 'status' => 'inactive' },
      { 'foo' => 'bar', 'count' => 3, 'status' => 'inactive' },
      { 'foo' => 'bar', 'count' => 3, 'status' => 'active' }
    ]
  end

  # The specification's FailingVCDiffDecoder: a VCDiffDecoder (VD2a) whose decode always
  # raises.
  def failing_vcdiff_decoder
    Object.new.tap do |decoder|
      decoder.define_singleton_method(:decode) { |_delta, _base| raise 'Failed to decode vcdiff delta' }
    end
  end

  with_protocol_variants do
    # UTS: realtime/integration/PC3/delta-decode-end-to-end-0
    it 'PC3 - Delta plugin decodes messages end-to-end' do
      skip no_real_decoder

      channel_name = "delta-PC3-#{random_id}"

      # Use a wrapping decoder that counts invocations
      decode_count = 0
      counting_decoder = UTS::VCDiffDecoder.new(on_decode: ->(_delta, _base) { decode_count += 1 })

      client = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol,
                                                plugins: { vcdiff: counting_decoder })

      in_background { client.connect }
      await_state(client.connection, :connected, timeout: 15)

      channel = client.channels.get(channel_name, params: { 'delta' => 'vcdiff' })

      channel.attach

      received_messages = []

      # Fail the test if the channel reattaches (decode failure).
      # NOTE: a listener runs on the dispatch thread, where raising can't fail the test, so
      # it records the failure; the wait below stops on it and the test then fails.
      reattach_failures = []
      channel.on(:attaching) do |change|
        reattach_failures << "Channel reattaching due to decode failure: #{change.reason}"
      end

      channel.subscribe { |msg| received_messages << msg }

      # Publish all messages sequentially
      (0...test_data.length).each do |i|
        channel.publish(i.to_s, test_data[i])
      end

      # Wait for all messages to be received
      await_condition('every message to be received', timeout: 15) do
        !reattach_failures.empty? || received_messages.length == test_data.length
      end
      expect(reattach_failures).to be_empty

      (0...test_data.length).each do |i|
        expect(received_messages[i].name).to eq(i.to_s)
        expect(received_messages[i].data).to eq(test_data[i])
      end

      # First message is sent as full payload, rest as deltas
      expect(decode_count).to eq(test_data.length - 1)

      in_background { client.close }
    end

    # UTS: realtime/integration/RTL19b/dissimilar-payloads-no-delta-0
    it 'RTL19b - Dissimilar payloads received without delta encoding' do
      skip no_real_decoder

      channel_name = "delta-dissimilar-#{random_id}"
      message_count = 5

      decode_count = 0
      counting_decoder = UTS::VCDiffDecoder.new(on_decode: ->(_delta, _base) { decode_count += 1 })

      client = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol,
                                                plugins: { vcdiff: counting_decoder })

      # Generate random binary payloads: 1KB each, completely dissimilar
      payloads = []
      (0...message_count).each do
        payloads << SecureRandom.random_bytes(1024)
      end

      in_background { client.connect }
      await_state(client.connection, :connected, timeout: 15)

      channel = client.channels.get(channel_name, params: { 'delta' => 'vcdiff' })

      channel.attach

      received_messages = []

      # Fail the test if the channel reattaches (decode failure).
      # NOTE: recorded and checked after the wait, as in PC3/delta-decode-end-to-end-0.
      reattach_failures = []
      channel.on(:attaching) do |change|
        reattach_failures << "Channel reattaching due to decode failure: #{change.reason}"
      end

      channel.subscribe { |msg| received_messages << msg }

      (0...message_count).each do |i|
        channel.publish(i.to_s, payloads[i])
      end

      await_condition('every message to be received', timeout: 15) do
        !reattach_failures.empty? || received_messages.length == message_count
      end
      expect(reattach_failures).to be_empty

      # All messages received with correct data
      (0...message_count).each do |i|
        expect(received_messages[i].name).to eq(i.to_s)
        expect(received_messages[i].data).to eq(payloads[i])
      end

      # The server is expected to send full messages (no deltas) for dissimilar random
      # binary payloads, but may still choose to generate deltas, so the decode count is
      # only logged.
      RSpec.configuration.reporter.message(
        "Decoder was called #{decode_count} times for #{message_count} dissimilar messages"
      )

      in_background { client.close }
    end

    # UTS: realtime/integration/PC3/no-deltas-without-param-1
    it 'PC3 - No deltas without delta channel param' do
      skip no_real_decoder

      channel_name = "delta-no-param-#{random_id}"

      decode_count = 0
      counting_decoder = UTS::VCDiffDecoder.new(on_decode: ->(_delta, _base) { decode_count += 1 })

      client = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol,
                                                plugins: { vcdiff: counting_decoder })

      in_background { client.connect }
      await_state(client.connection, :connected, timeout: 15)

      # Attach WITHOUT delta params
      channel = client.channels.get(channel_name)

      channel.attach

      received_messages = []
      channel.subscribe { |msg| received_messages << msg }

      (0...test_data.length).each do |i|
        channel.publish(i.to_s, test_data[i])
      end

      await_condition('every message to be received', timeout: 15) do
        received_messages.length == test_data.length
      end

      (0...test_data.length).each do |i|
        expect(received_messages[i].name).to eq(i.to_s)
        expect(received_messages[i].data).to eq(test_data[i])
      end

      # No deltas: decoder was never called
      expect(decode_count).to eq(0)

      in_background { client.close }
    end

    # UTS: realtime/integration/RTL18/recovery-message-id-mismatch-0
    it 'RTL18, RTL18b, RTL18c, RTL20 - Recovery after last message ID mismatch' do
      skip no_real_decoder

      channel_name = "delta-recovery-mismatch-#{random_id}"

      decode_count = 0
      counting_decoder = UTS::VCDiffDecoder.new(on_decode: ->(_delta, _base) { decode_count += 1 })

      client = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol,
                                                plugins: { vcdiff: counting_decoder })

      in_background { client.connect }
      await_state(client.connection, :connected, timeout: 15)

      channel = client.channels.get(channel_name, params: { 'delta' => 'vcdiff' })

      channel.attach

      received_messages = []
      attaching_reasons = []

      channel.on(:attaching) do |change|
        attaching_reasons << change.reason
      end

      channel.subscribe { |msg| received_messages << msg }

      # Publish the first batch and wait for it to arrive, so the client has processed it
      # before the stored ID is cleared.
      (0..2).each do |i|
        channel.publish(i.to_s, test_data[i])
      end

      await_condition('the first 3 messages to be received', timeout: 15) do
        received_messages.length >= 3
      end

      # Simulate a message gap by clearing the stored last message ID, so the next delta
      # fails the RTL20 check.
      # NOTE: the specification leaves the mechanism to the implementation
      # (channel._lastPayload.messageId). This reads it as a private seam on the channel,
      # clear_last_payload_message_id, which the client has yet to provide.
      channel.__send__(:clear_last_payload_message_id)

      # Publish the remaining messages: the server should send these as deltas, which fail
      # the RTL20 check and trigger recovery
      (3...test_data.length).each do |i|
        channel.publish(i.to_s, test_data[i])
      end

      # Recovery reattaches and the server resends from the channelSerial
      await_condition('a message under every name', timeout: 30) do
        names = received_messages.map(&:name).uniq
        (0...test_data.length).all? { |i| names.include?(i.to_s) }
      end

      # All messages were eventually received with correct data (may have duplicates from the
      # server resending after recovery)
      (0...test_data.length).each do |i|
        msg = received_messages.find { |m| m.name == i.to_s }
        expect(msg).not_to be_nil
        expect(msg.data).to eq(test_data[i])
      end

      # RTL18c: Recovery was triggered with error code 40018
      expect(attaching_reasons.length).to be >= 1
      expect(attaching_reasons[0].code).to eq(40018)

      in_background { client.close }
    end

    # UTS: realtime/integration/RTL18/recovery-decode-failure-1
    it 'RTL18, RTL18c - Recovery after decode failure' do
      channel_name = "delta-recovery-decode-#{random_id}"

      # Decoder that always fails
      failing_decoder = failing_vcdiff_decoder

      client = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol,
                                                plugins: { vcdiff: failing_decoder })

      in_background { client.connect }
      await_state(client.connection, :connected, timeout: 15)

      channel = client.channels.get(channel_name, params: { 'delta' => 'vcdiff' })

      channel.attach

      received_messages = []
      attaching_reasons = []

      channel.on(:attaching) do |change|
        attaching_reasons << change.reason
      end

      channel.subscribe { |msg| received_messages << msg }

      (0...test_data.length).each do |i|
        channel.publish(i.to_s, test_data[i])
      end

      # The first message arrives as non-delta, the second triggers a decode failure and
      # recovery, then the remaining messages arrive after the reattach
      await_condition('every message to be received', timeout: 30) do
        received_messages.length >= test_data.length
      end

      # All messages eventually received with correct data
      (0...test_data.length).each do |i|
        msg = received_messages.find { |m| m.name == i.to_s }
        expect(msg).not_to be_nil
        expect(msg.data).to eq(test_data[i])
      end

      # RTL18c: At least one recovery was triggered
      expect(attaching_reasons.length).to be >= 1
      expect(attaching_reasons[0].code).to eq(40018)

      in_background { client.close }
    end

    # UTS: realtime/integration/PC3/no-plugin-causes-failed-2
    it 'PC3 - No plugin causes FAILED state',
       spec_error: 'features.md defines no FAILED state or 40019 for a missing vcdiff plugin (40019 is only for a ' \
                   'missing Objects plugin, RSL16b/RTL27b), and RTL18 requires the 40018 reattach recovery when a ' \
                   'vcdiff delta fails to decode' do
      channel_name = "delta-no-plugin-#{random_id}"

      # Subscriber: no vcdiff plugin, but requests the delta channel param
      subscriber = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)

      # Publisher: separate connection, publishes without the delta param
      publisher = sandbox_realtime_client(api_key, use_binary_protocol: use_binary_protocol)

      in_background { subscriber.connect }
      in_background { publisher.connect }
      await_state(subscriber.connection, :connected, timeout: 15)
      await_state(publisher.connection, :connected, timeout: 15)

      sub_channel = subscriber.channels.get(channel_name, params: { 'delta' => 'vcdiff' })

      sub_channel.attach

      # Publisher uses a plain channel (no delta param)
      pub_channel = publisher.channels.get(channel_name)
      pub_channel.attach

      # Publish enough messages to trigger delta encoding on the subscriber
      (0...test_data.length).each do |i|
        pub_channel.publish(i.to_s, test_data[i])
      end

      # The subscriber's channel should become FAILED when it receives a delta it cannot
      # decode (no vcdiff plugin registered)
      await_state(sub_channel, :failed, timeout: 15)

      expect(sub_channel.state).to eq(:failed)
      expect(sub_channel.error_reason.code).to eq(40019)

      in_background { subscriber.close }
      in_background { publisher.close }
    end
  end
end
