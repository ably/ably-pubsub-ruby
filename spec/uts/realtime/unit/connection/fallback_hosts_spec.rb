# frozen_string_literal: true

# Derived from uts/realtime/unit/connection/fallback_hosts_test.md in ably/specification.
#
# Spec points: RTN17, RTN17e, RTN17f, RTN17f1, RTN17g, RTN17h, RTN17i, RTN17j

require 'uts/uts_helper'

# NOTE: only two of these tests give the client a mock HTTP client. In the others, the
# connectivity check RTN17j makes before trying a fallback host goes to the real
# connectivityCheckUrl, as the specification leaves it.
RSpec.describe 'UTS realtime/unit/connection/fallback_hosts' do
  # The specification's EXTRACT_FALLBACK_ID: the datacenter letter of a fallback host,
  # +b+ for +main.b.fallback.ably-realtime.com+.
  def extract_fallback_id(host)
    host.to_s[/\.([a-e])\.fallback\./, 1]
  end

  def send_connected(conn)
    conn.send_to_client(
      action: :connected,
      connection_id: 'connection-id',
      connection_key: 'connection-key',
      connection_details: {
        connection_key: 'connection-key',
        max_idle_interval: 15_000,
        connection_state_ttl: 120_000
      }
    )
  end

  # UTS: realtime/unit/RTN17i/prefer-primary-domain-0
  it 'RTN17i - Always prefer primary domain first',
     spec_error: 'RTN15a/RTN15h3 reconnect at once after a CONNECTED transport closes, so the reconnect reaches ' \
                 'the first handler, which leaves it unanswered, before the test can replace the handler' do
    channel_name = "test-RTN17i-#{random_id}" # unused, as in the specification
    connection_attempts = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        # Record which host was attempted
        connection_attempts << { host: conn.url.host, attempt_number: connection_attempts.length + 1 }

        if connection_attempts.length == 1
          # First attempt (to primary): fail
          conn.respond_with_refused
        elsif connection_attempts.length == 2
          # Second attempt (to fallback): succeed
          conn.respond_with_success
          send_connected(conn)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    # NOTE: not in the specification; recorded so the transient DISCONNECTED below can be
    # awaited.
    state_changes = record_state_changes(client.connection)

    # First connection attempt
    in_background { client.connect }

    # Wait for successful connection (after trying primary then fallback)
    await_state(client.connection, :connected, timeout: 10)

    # Now force a disconnection
    mock_ws.active_connection.close

    # Wait for DISCONNECTED
    # NOTE: AWAIT_STATE disconnected. RTN15a/RTN15h3 make the client reconnect at once
    # after losing a CONNECTED transport, so DISCONNECTED may pass straight through; the
    # test waits for it in the recorded changes instead. That reconnect can still reach
    # the first handler, which leaves a third attempt unanswered, before the handler
    # below replaces it: hence the spec_error gate.
    await_condition('DISCONNECTED', timeout: 5) { state_changes.any? { |change| change.current == :disconnected } }

    # Clear previous attempts
    connection_attempts.clear

    # Allow next connection to primary to succeed
    mock_ws.on_connection_attempt = lambda do |conn|
      connection_attempts << { host: conn.url.host, attempt_number: connection_attempts.length + 1 }
      conn.respond_with_success
      conn.send_to_client(
        action: :connected,
        connection_id: 'connection-id-2',
        connection_key: 'connection-key-2',
        connection_details: {
          connection_key: 'connection-key-2',
          max_idle_interval: 15_000,
          connection_state_ttl: 120_000
        }
      )
    end

    # Wait for automatic reconnection
    await_state(client.connection, :connected, timeout: 10)

    # The reconnection attempt should have tried primary domain first
    expect(connection_attempts.length).to be >= 1
    first_host = connection_attempts[0][:host]
    expect(first_host == 'realtime.ably.io' || first_host.include?('realtime.ably')).to be(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTN17f/fallback-on-error-0
  it 'RTN17f - Errors that necessitate fallback host usage' do
    connection_attempts = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempts << conn.url.host

        if connection_attempts.length == 1
          # Primary domain: unresolvable (simulated)
          # NOTE: the specification writes conn.respond_with_error("Host unresolvable"), but
          # respond_with_error takes an ERROR ProtocolMessage, and a connection-level ERROR
          # means FAILED (RTN14g), not a fallback. Read as the DNS failure the comment
          # describes (RSC15l1).
          conn.respond_with_dns_error
        else
          # Fallback domain: succeeds
          conn.respond_with_success
          send_connected(conn)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for successful connection via fallback
    await_state(client.connection, :connected, timeout: 10)

    # Should have tried at least 2 hosts (primary + fallback)
    expect(connection_attempts.length).to be >= 2

    # First attempt was to primary domain
    expect(connection_attempts[0]).to include('realtime.ably')

    # Second attempt was to a fallback domain
    expect(connection_attempts[1]).to include('fallback')
    close_client(client)
  end

  # UTS: realtime/unit/RTN17f1/disconnected-5xx-fallback-0
  it 'RTN17f1 - DISCONNECTED with 5xx status triggers fallback' do
    connection_attempts = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempts << conn.url.host

        if connection_attempts.length == 1
          # Primary domain: connect then send DISCONNECTED with 503 and close
          conn.respond_with_success
          conn.send_to_client_and_close(
            action: :disconnected,
            error: { code: 50_003, status_code: 503, message: 'Service temporarily unavailable' }
          )
        else
          # Fallback domain: succeeds
          conn.respond_with_success
          send_connected(conn)
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for successful connection via fallback
    await_state(client.connection, :connected, timeout: 10)

    # Should have tried at least 2 hosts
    expect(connection_attempts.length).to be >= 2

    # First was primary, second was fallback
    expect(connection_attempts[0]).to include('realtime.ably')
    expect(connection_attempts[1]).to include('fallback')
    close_client(client)
  end

  # UTS: realtime/unit/RTN17j/connectivity-check-before-fallback-0
  it 'RTN17j - Connectivity check before fallback' do
    channel_name = "test-RTN17j-#{random_id}" # unused, as in the specification
    http_requests = []
    connection_attempts = []

    # Mock HTTP client for connectivity check
    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        http_requests << { url: req.url.to_s, method: req.method }

        if req.url.to_s.include?('internet-up')
          # Connectivity check succeeds
          req.respond_with(200, 'yes', 'Content-Type' => 'text/plain')
        else
          # Token requests etc
          req.respond_with(200, {
            'token' => 'test_token',
            'keyName' => 'appId.keyId',
            'issued' => now_ms,
            'expires' => now_ms + 3_600_000,
            'capability' => '{"*":["*"]}'
          })
        end
      end
    )

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempts << conn.url.host

        if connection_attempts.length == 1
          # Primary domain fails
          conn.respond_with_timeout
        else
          # Fallback succeeds
          conn.respond_with_success
          send_connected(conn)
        end
      end
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for successful connection
    # NOTE: fake timers are off, so the primary attempt times out after the default
    # realtimeRequestTimeout (10 s) of real time, as in the specification.
    await_state(client.connection, :connected, timeout: 15)

    # Connectivity check should have been performed
    connectivity_checks = http_requests.select { |req| req[:url].include?('internet-up') }
    expect(connectivity_checks.length).to be >= 1

    # Connectivity check was a GET request
    expect(connectivity_checks[0][:method]).to eq('GET')

    # Connection attempts proceeded to fallback after check
    expect(connection_attempts.length).to be >= 2
    close_client(client)
  end

  # UTS: realtime/unit/RTN17g/empty-fallback-set-error-0
  it 'RTN17g - Empty fallback set results in immediate error' do
    connection_attempts = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempts << conn.url.host
        # Connection fails
        conn.respond_with_refused
      end
    )

    # Use custom endpoint which results in empty fallback set (REC2c2)
    # NOTE: the specification sets realtimeHost: "custom.example.com", the deprecated
    # option of REC1d. ably-ruby has no realtime_host; an endpoint that is a hostname
    # gives the same primary domain and the same empty fallback set (REC1b2, REC2c2).
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', endpoint: 'custom.example.com', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for DISCONNECTED (should not try fallbacks)
    await_state(client.connection, :disconnected, :failed, timeout: 5)

    # Give it time to potentially try fallbacks (it shouldn't)
    # NOTE: the specification waits 2000ms of real time. Processing pending events is
    # enough: a fallback attempt would follow the failure without waiting on a timer.
    process_pending_events

    # Should have only tried the custom host once, no fallbacks
    expect(connection_attempts.length).to eq(1)
    expect(connection_attempts[0]).to eq('custom.example.com')
    close_client(client)
  end

  # UTS: realtime/unit/RTN17h/fallback-domains-from-rec2-0
  it 'RTN17h - Fallback domains determined by REC2' do
    connection_attempts = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempts << conn.url.host

        if connection_attempts.length == 1
          # Primary fails
          conn.respond_with_refused
        else
          # Fallback succeeds
          conn.respond_with_success
          send_connected(conn)
        end
      end
    )

    # Use default configuration (should use default fallback hosts)
    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for successful connection
    await_state(client.connection, :connected, timeout: 10)

    # Should have tried primary then fallback
    expect(connection_attempts.length).to be >= 2

    # Second attempt should be a default fallback host
    # Default fallback pattern: *.a|b|c|d|e.fallback.ably-realtime.com
    fallback_host = connection_attempts[1]
    expect(fallback_host).to include('fallback.ably-realtime.com')
    expect(fallback_host).to match(/\.[abcde]\.fallback\.ably-realtime\.com\z/)
    close_client(client)
  end

  # UTS: realtime/unit/RTN17j/fallback-random-order-1
  it 'RTN17j - Fallback hosts tried in random order' do
    # Run multiple test iterations to check randomness
    fallback_orders = []

    [1, 2, 3, 4, 5].each do |_iteration|
      connection_attempts = []

      mock_ws = UTS::MockWebSocket.new(
        on_connection_attempt: lambda do |conn|
          connection_attempts << conn.url.host

          if connection_attempts.length <= 3
            # Primary and first 2 fallbacks fail
            conn.respond_with_refused
          else
            # Third fallback succeeds
            conn.respond_with_success
            send_connected(conn)
          end
        end
      )

      client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)

      in_background { client.connect }

      await_state(client.connection, :connected, timeout: 15)

      # Record the order of fallback hosts (skip primary at index 0)
      fallback_order = connection_attempts[1..]
      fallback_orders << fallback_order

      # NOTE: the specification's await client.close(). The mock doesn't answer CLOSE,
      # so close_client answers it, rather than close waiting out realtimeRequestTimeout.
      close_client(client)
    end

    # At least one iteration should have different order than another
    # (This is probabilistic - with 5 iterations and 5 fallback hosts,
    # we should see some variation)
    unique_orders = fallback_orders.uniq.length
    expect(unique_orders).to be >= 2

    # Note: This test may occasionally fail due to randomness
    # In production, this should use a larger sample size
  end

  # UTS: realtime/unit/RTN17e/http-uses-same-fallback-0
  it 'RTN17e - HTTP requests use same fallback host as realtime connection',
     spec_error: 'the mock HTTP client answers the RTN17j connectivity check with {} and no "yes", ' \
                 'so a client following RTN17j does not go on to a fallback host' do
    channel_name = "test-RTN17e-#{random_id}"
    connection_attempts = []
    http_requests = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempts << conn.url.host

        if connection_attempts.length == 1
          # Primary fails
          conn.respond_with_refused
        else
          # Fallback succeeds
          conn.respond_with_success
          send_connected(conn)
        end
      end
    )

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        http_requests << { url: req.url.to_s, host: req.url.host }

        # Respond successfully to HTTP requests
        if req.url.path.include?('/history')
          req.respond_with(200, { 'items' => [], 'start' => 0, 'end' => 0 })
        else
          req.respond_with(200, {})
        end
      end
    )

    client = realtime_client(mock_ws, mock_http: mock_http, key: 'appId.keyId:keySecret', auto_connect: false)

    # Start connection
    in_background { client.connect }

    # Wait for successful connection to fallback
    await_state(client.connection, :connected, timeout: 10)

    # Determine which fallback host we're connected to
    connected_fallback_host = connection_attempts[1]

    # Make an HTTP request (e.g., channel history)
    channel = client.channels.get(channel_name)
    channel.history

    # Wait for HTTP request to complete
    # NOTE: the specification waits 500ms of real time. history blocks until its request
    # completes, so processing pending events is enough.
    process_pending_events

    # At least one HTTP request should have been made
    history_requests = http_requests.select { |req| req[:url].include?('/history') }
    expect(history_requests.length).to be >= 1

    # HTTP request should have used the same fallback host
    # Note: The exact host matching logic may vary by implementation
    # Some SDKs may convert WebSocket host to REST host pattern
    history_host = history_requests[0][:host]

    # NOTE: the specification lists two acceptable outcomes, (A) the same host or (B) the
    # same fallback datacenter, each with an ASSERT. Read as either one holding.
    expect(
      history_host == connected_fallback_host ||
        extract_fallback_id(history_host) == extract_fallback_id(connected_fallback_host)
    ).to be(true)
    close_client(client)
  end
end
