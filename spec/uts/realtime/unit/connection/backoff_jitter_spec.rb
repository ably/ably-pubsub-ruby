# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/backoff_jitter_test.md in ably/specification.
#
# Spec points: RTB1, RTB1a, RTB1b

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/connection/backoff_jitter' do
  # NOTE: the RTB1a and RTB1b tests call the client's backoff and jitter functions directly,
  # as the specification's implementation notes allow. They are internal:
  # Ably::PubSub::Realtime::Backoff.backoff_coefficient(retry_count) and
  # Ably::PubSub::Realtime::Backoff.jitter_coefficient. Nothing here seeds or stubs the random
  # source: every assertion is a range, as the specification's "Jitter Seeding" note says.

  # UTS: realtime/unit/RTB1a/backoff-coefficient-sequence-0
  it 'RTB1a - Backoff coefficient follows min((n+2)/3, 2) for successive retries' do
    # Expected values:
    # n=1: min((1+2)/3, 2) = min(1, 2) = 1.0
    # n=2: min((2+2)/3, 2) = min(4/3, 2) = 1.333...
    # n=3: min((3+2)/3, 2) = min(5/3, 2) = 1.666...
    # n=4: min((4+2)/3, 2) = min(2, 2) = 2.0
    # n=5: min((5+2)/3, 2) = min(7/3, 2) = 2.0
    # n=10: min((10+2)/3, 2) = min(4, 2) = 2.0

    # Calculate backoff coefficients for retries 1 through 10
    coefficients = []
    (1..10).each do |n|
      coefficient = Ably::PubSub::Realtime::Backoff.backoff_coefficient(n)
      coefficients << coefficient
    end

    # Verify exact values for the first few retries
    expect(coefficients[0]).to eq(1.0)        # n=1: (1+2)/3 = 1
    expect(coefficients[1]).to eq(4.0 / 3.0)  # n=2: (2+2)/3 = 4/3
    expect(coefficients[2]).to eq(5.0 / 3.0)  # n=3: (3+2)/3 = 5/3
    expect(coefficients[3]).to eq(2.0)        # n=4: (4+2)/3 = 2, capped at 2

    # Verify all subsequent retries are capped at 2.0
    (3..9).each do |i|
      expect(coefficients[i]).to eq(2.0)
    end
  end

  # UTS: realtime/unit/RTB1b/jitter-coefficient-range-0
  it 'RTB1b - Jitter coefficient is between 0.8 and 1.0' do
    sample_count = 1000
    jitter_values = []

    sample_count.times do
      jitter = Ably::PubSub::Realtime::Backoff.jitter_coefficient
      jitter_values << jitter
    end

    # All values must be within [0.8, 1.0]
    jitter_values.each do |jitter|
      expect(jitter).to be >= 0.8
      expect(jitter).to be <= 1.0
    end

    # Verify approximate uniformity: the mean should be close to 0.9
    # (the midpoint of 0.8 and 1.0). Allow some tolerance for randomness.
    mean = jitter_values.sum / sample_count
    expect(mean).to be >= 0.85
    expect(mean).to be <= 0.95

    # Verify spread: not all values are the same (degenerate case)
    min_value = jitter_values.min
    max_value = jitter_values.max
    expect(max_value - min_value).to be > 0.05
  end

  # UTS: realtime/unit/RTB1/disconnected-retry-delay-0
  it 'RTB1 - Combined retry delay for DISCONNECTED connections',
     spec_error: 'starts the cycle with a transport drop from CONNECTED, whose DISCONNECTED reconnects at once ' \
                 '(RTN15a, as connection_failures RTN15a-0 expects) with no RTB1 delay, yet reads it as retry 1' do
    connection_attempt_count = 0
    retry_delays = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1

        if connection_attempt_count == 1
          # Initial connection succeeds
          conn.respond_with_success(
            action: :connected,
            connection_id: 'connection-id',
            connection_key: 'connection-key',
            connection_details: {
              connection_key: 'connection-key',
              max_idle_interval: 15_000,
              connection_state_ttl: 60_000
            }
          )
        else
          # All reconnection attempts fail
          conn.respond_with_refused
        end
      end
    )

    # In seconds, as ably-ruby's durations are: the specification's 2000 ms. retry_in is in
    # seconds too, so the assertions below compare like with like.
    disconnected_retry_timeout = 2

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      disconnected_retry_timeout: disconnected_retry_timeout,
      auto_connect: false,
      use_binary_protocol: false
    )

    # Capture retryIn from DISCONNECTED state changes
    client.connection.on do |change|
      retry_delays << change.retry_in if change.current == :disconnected
    end

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    # Simulate unexpected disconnect to trigger reconnection cycle
    ws_connection = mock_ws.events.find { |e| e.type == :connection_success }.data
    ws_connection.simulate_disconnect

    # Advance time in increments to allow multiple retry cycles.
    # Each retry fails (respond_with_refused), producing another DISCONNECTED
    # state change with a retryIn value.
    # We want at least 5 DISCONNECTED events to verify the backoff sequence.
    30.times do
      advance_time(5000)
      break if retry_delays.length >= 5
    end

    expect(retry_delays.length).to be >= 5

    # NOTE: this reads the first DISCONNECTED after the transport drops as retry 1. If the
    # client passes through DISCONNECTED on its immediate RTN15a reconnect (as the RTN15a test
    # in connection_failures expects it to), that change carries no RTB1 delay, and the
    # specification doesn't say whether it should be counted.

    # For each retry, verify retryIn is within the expected range:
    # retryIn = disconnectedRetryTimeout * backoff(n) * jitter
    # where jitter is in [0.8, 1.0]

    # Retry 1: backoff = 1.0, range = [2000*0.8, 2000*1.0] = [1600, 2000]
    expect(retry_delays[0]).to be >= disconnected_retry_timeout * 1.0 * 0.8
    expect(retry_delays[0]).to be <= disconnected_retry_timeout * 1.0 * 1.0

    # Retry 2: backoff = 4/3, range = [2000*4/3*0.8, 2000*4/3*1.0] = [2133, 2667]
    expect(retry_delays[1]).to be >= disconnected_retry_timeout * (4.0 / 3.0) * 0.8
    expect(retry_delays[1]).to be <= disconnected_retry_timeout * (4.0 / 3.0) * 1.0

    # Retry 3: backoff = 5/3, range = [2000*5/3*0.8, 2000*5/3*1.0] = [2667, 3333]
    expect(retry_delays[2]).to be >= disconnected_retry_timeout * (5.0 / 3.0) * 0.8
    expect(retry_delays[2]).to be <= disconnected_retry_timeout * (5.0 / 3.0) * 1.0

    # Retry 4+: backoff = 2.0 (capped), range = [2000*2*0.8, 2000*2*1.0] = [3200, 4000]
    expect(retry_delays[3]).to be >= disconnected_retry_timeout * 2.0 * 0.8
    expect(retry_delays[3]).to be <= disconnected_retry_timeout * 2.0 * 1.0

    expect(retry_delays[4]).to be >= disconnected_retry_timeout * 2.0 * 0.8
    expect(retry_delays[4]).to be <= disconnected_retry_timeout * 2.0 * 1.0

    # Verify the delays are monotonically non-decreasing (on average),
    # accounting for jitter. The max of retry n should be <= max of retry n+1
    # when backoff is increasing.
    close_client(client)
  end

  # UTS: realtime/unit/RTB1/suspended-channel-retry-delay-1
  it 'RTB1 - Combined retry delay for SUSPENDED channels',
     spec_error: 'triggers the re-attach with a channel ERROR, but RTL14 moves a channel that receives ERROR to ' \
                 'FAILED; only a server DETACHED re-attaches (RTL13a), so the channel never becomes SUSPENDED' do
    channel_name = "test-RTB1-channel-#{random_id}"
    connection_attempt_count = 0
    retry_delays = []
    attach_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success(
          action: :connected,
          connection_id: 'connection-id',
          connection_key: 'connection-key',
          connection_details: {
            connection_key: 'connection-key',
            max_idle_interval: 15_000,
            connection_state_ttl: 120_000
          }
        )
      end,
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          attach_count += 1
          if attach_count == 1
            # First attach succeeds
            mock_ws.active_connection.send_to_client(action: :attached, channel: msg.channel, flags: 0)
          else
            # All subsequent re-attach attempts fail with DETACHED
            # (per RTL13b, this triggers SUSPENDED state)
            mock_ws.active_connection.send_to_client(
              action: :detached,
              channel: msg.channel,
              error: { code: 90_001, status_code: 500, message: 'Channel re-attach failed' }
            )
          end
        end
      end
    )

    # In seconds, as ably-ruby's durations are: the specification's 3000 ms. retry_in is in
    # seconds too, so the assertions below compare like with like.
    channel_retry_timeout = 3

    client = realtime_client(
      mock_ws,
      key: 'appId.keyId:keySecret',
      channel_retry_timeout: channel_retry_timeout,
      auto_connect: false,
      use_binary_protocol: false
    )

    enable_fake_timers

    in_background { client.connect }
    await_state(client.connection, :connected)

    channel = client.channels.get(channel_name)

    # Capture retryIn from SUSPENDED state changes
    channel.on do |change|
      retry_delays << change.retry_in if change.current == :suspended
    end

    # Initial attach succeeds
    channel.attach
    await_state(channel, :attached)

    # Server sends ERROR on the channel, triggering re-attach (RTL13b).
    # The re-attach will fail (DETACHED response), causing SUSPENDED state.
    mock_ws.active_connection.send_to_client(
      action: :error,
      channel: channel_name,
      error: { code: 90_001, status_code: 500, message: 'Channel error' }
    )

    # Advance time in increments to allow multiple SUSPENDED -> ATTACHING cycles.
    # Each re-attach fails, producing another SUSPENDED with retryIn.
    30.times do
      advance_time(7000)
      break if retry_delays.length >= 4
    end

    expect(retry_delays.length).to be >= 4

    # Retry 1: backoff = 1.0, range = [3000*0.8, 3000*1.0] = [2400, 3000]
    expect(retry_delays[0]).to be >= channel_retry_timeout * 1.0 * 0.8
    expect(retry_delays[0]).to be <= channel_retry_timeout * 1.0 * 1.0

    # Retry 2: backoff = 4/3, range = [3000*4/3*0.8, 3000*4/3*1.0] = [3200, 4000]
    expect(retry_delays[1]).to be >= channel_retry_timeout * (4.0 / 3.0) * 0.8
    expect(retry_delays[1]).to be <= channel_retry_timeout * (4.0 / 3.0) * 1.0

    # Retry 3: backoff = 5/3, range = [3000*5/3*0.8, 3000*5/3*1.0] = [4000, 5000]
    expect(retry_delays[2]).to be >= channel_retry_timeout * (5.0 / 3.0) * 0.8
    expect(retry_delays[2]).to be <= channel_retry_timeout * (5.0 / 3.0) * 1.0

    # Retry 4: backoff = 2.0 (capped), range = [3000*2*0.8, 3000*2*1.0] = [4800, 6000]
    expect(retry_delays[3]).to be >= channel_retry_timeout * 2.0 * 0.8
    expect(retry_delays[3]).to be <= channel_retry_timeout * 2.0 * 1.0

    close_client(client)
  end
end
