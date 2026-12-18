# frozen_string_literal: true

# Derived from uts/realtime/unit/client/realtime_timeouts.md in ably/specification.
#
# Spec points: RTC7
#
# Durations in ably-ruby options are seconds: the specification's
# realtimeRequestTimeout: 500 is realtime_request_timeout: 0.5.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/client/realtime_timeouts' do
  # The CONNECTED message the tests in this file answer a connection attempt with.
  def connected_reply(max_idle_interval: 15_000)
    {
      action: :connected,
      connection_id: 'connection-id',
      connection_key: 'connection-key',
      connection_details: {
        connection_key: 'connection-key',
        max_idle_interval: max_idle_interval,
        connection_state_ttl: 120_000
      }
    }
  end

  # UTS: realtime/unit/RTC7/attach-request-timeout-0
  it 'RTC7 - realtimeRequestTimeout applied to channel attach' do
    channel_name = "test-RTC7-attach-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end,
      on_message_from_client: lambda do |msg|
        # Do NOT respond to ATTACH — simulate timeout
        next if msg.action == :attach
      end
    )
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, realtime_request_timeout: 0.5)

    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Start attach — will not get a response
    attach_future = in_background { channel.attach }

    # NOTE: not in the specification. attach runs on another thread here, so the test waits
    # until the channel is ATTACHING (and its timeout is scheduled) before it advances
    # time; otherwise the advance could run before the attach starts.
    await_state(channel, :attaching)

    # Advance past the custom timeout
    advance_time(600)

    # Attach should fail
    error = nil
    expect { attach_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    # The timeout used the custom value (500ms), not the default (10000ms)
    expect(error).not_to be_nil
    # Channel should be in SUSPENDED state (RTL4f: attach timeout → SUSPENDED)
    expect(channel.state).to eq(:suspended)
    close_client(client)
  end

  # UTS: realtime/unit/RTC7/detach-request-timeout-1
  it 'RTC7 - realtimeRequestTimeout applied to channel detach' do
    channel_name = "test-RTC7-detach-#{random_id}"
    ignore_detach = false

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        conn.send_to_client(connected_reply)
      end,
      on_message_from_client: lambda do |msg|
        # Do NOT respond to DETACH once ignore_detach is set — simulate timeout
        next if msg.action == :detach && ignore_detach

        mock_ws.send_to_client(action: :attached, channel: channel_name, flags: 0) if msg.action == :attach
      end
    )
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false, realtime_request_timeout: 0.5)

    channel = client.channels.get(channel_name)

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)
    channel.attach

    # Now ignore DETACH messages
    ignore_detach = true

    # Start detach — will not get a response
    detach_future = in_background { channel.detach }

    # NOTE: not in the specification. detach runs on another thread here, so the test waits
    # until the channel is DETACHING (and its timeout is scheduled) before it advances
    # time; otherwise the advance could run before the detach starts.
    await_state(channel, :detaching)

    # Advance past the custom timeout
    advance_time(600)

    # Detach should fail
    error = nil
    expect { detach_future.value }.to raise_error(Ably::Exceptions::BaseAblyException) { |e| error = e }

    # The timeout used the custom value (500ms), not the default (10000ms)
    expect(error).not_to be_nil
    # Channel should still be in ATTACHED state (RTL5f: detach timeout → back to ATTACHED)
    expect(channel.state).to eq(:attached)
    close_client(client)
  end

  # UTS: realtime/unit/RTC7/disconnected-retry-timeout-2
  it 'RTC7 - disconnectedRetryTimeout controls reconnection delay' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        if connection_attempt_count == 1
          # Initial connection succeeds
          conn.respond_with_success
          conn.send_to_client(connected_reply(max_idle_interval: 0))
        else
          # All subsequent attempts fail
          conn.respond_with_refused
        end
      end
    )

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: ->(req) { req.respond_with(200, 'yes') }
    )

    client = realtime_client(
      mock_ws,
      mock_http: mock_http,
      key: 'appId.keyId:keySecret',
      auto_connect: false,
      disconnected_retry_timeout: 2,
      fallback_hosts: []
    )

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)
    expect(connection_attempt_count).to eq(1)

    # Force disconnection — triggers RTN15a immediate retry (which fails),
    # then schedules timer-based retry using disconnectedRetryTimeout
    mock_ws.active_connection.close

    # Wait for the immediate retry to fail and state to return to DISCONNECTED
    await_state(client.connection, :disconnected)

    # Record attempts after the immediate retry cycle
    count_after_immediate = connection_attempt_count

    # Advance time by less than the custom timeout — no new retry yet
    advance_time(1500)
    expect(connection_attempt_count).to eq(count_after_immediate)

    # Advance past the custom timeout (2000ms + jitter margin)
    advance_time(1500)

    # A new reconnection attempt was made after the custom delay
    expect(connection_attempt_count).to be > count_after_immediate
    close_client(client)
  end

  # UTS: realtime/unit/RTC7/default-timeouts-applied-3
  it 'RTC7 - default timeouts applied when not configured' do
    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    # Default values per spec (TO3l*)
    # NOTE: client.options reads the resolved options, defaults included, in seconds as
    # every ably-ruby duration option is (10000 ms is 10).
    expect(client.options[:realtime_request_timeout]).to eq(10)
    expect(client.options[:disconnected_retry_timeout]).to eq(15)
    expect(client.options[:suspended_retry_timeout]).to eq(30)
    expect(client.options[:http_open_timeout]).to eq(4)
    expect(client.options[:http_request_timeout]).to eq(10)
    close_client(client)
  end
end
