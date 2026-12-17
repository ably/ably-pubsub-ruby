# frozen_string_literal: true

# Derived from uts/realtime/unit/auth/token_expiry_non_renewable_test.md in ably/specification.
#
# Spec points: RSA4a, RSA4a1, RSA4a2
#
# The specification's logHandler is rendered, as in rest/unit/logging, as a ::Logger
# passed as +logger:+ whose formatter records each line; LOG_INFO is +log_level: :info+.

require 'logger'
require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/auth/token_expiry_non_renewable' do
  # The specification's log_handler: a Ruby Logger that appends { level:, message: } to
  # +captured_log_messages+ for every line it lets through.
  def capturing_logger(captured_log_messages)
    ::Logger.new(StringIO.new).tap do |logger|
      logger.formatter = lambda do |severity, _time, _progname, message|
        captured_log_messages << { level: severity.downcase.to_sym, message: message.to_s }
        ''
      end
    end
  end

  # UTS: realtime/unit/RSA4a1/non-renewable-token-logs-warning-0
  it 'RSA4a1 - Instantiation with non-renewable token logs info-level warning' do
    captured_log_messages = []

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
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
    )

    # Instantiate with token only — no key, no authCallback, no authUrl
    client = realtime_client(
      mock_ws,
      token: 'non-renewable-token',
      auto_connect: false,
      use_binary_protocol: false,
      logger: capturing_logger(captured_log_messages),
      log_level: :info
    )

    # A log message at info level with error code 40171 should have been emitted
    info_messages = captured_log_messages.select { |m| m[:level] == :info }
    has_40171_message = info_messages.any? do |m|
      m[:message].include?('40171') || (m[:message].include?('no means') && m[:message].include?('renew'))
    end
    expect(has_40171_message).to be(true)

    # TI5: log message should include the help URL
    has_help_url = info_messages.any? { |m| m[:message].include?('https://help.ably.io/error/40171') }
    expect(has_help_url).to be(true)

    close_client(client)
  end

  # UTS: realtime/unit/RSA4a2/token-error-non-renewable-failed-0
  it 'RSA4a2 - Server token error with non-renewable token transitions to FAILED' do
    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        conn.respond_with_success
        # Server responds with token error (40142 = token expired)
        conn.send_to_client_and_close(
          action: :error,
          error: { code: 40142, status_code: 401, message: 'Token expired' }
        )
      end
    )

    # Client with token only — no means to renew
    client = realtime_client(mock_ws, token: 'expired-token', auto_connect: false, use_binary_protocol: false)

    state_changes = []
    client.connection.on { |change| state_changes << change }

    in_background { client.connect }

    await_state(client.connection, :failed, timeout: 5)

    # Connection transitioned to FAILED (not DISCONNECTED — no retry)
    expect(client.connection.state).to eq(:failed)

    # Error reason has code 40171 (non-renewable token error)
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(40171)

    # State change event also carries the error
    failed_changes = state_changes.select { |c| c.current == :failed }
    expect(failed_changes.length).to eq(1)
    expect(failed_changes[0].reason).not_to be_nil
    expect(failed_changes[0].reason.code).to eq(40171)

    close_client(client)
  end

  # UTS: realtime/unit/RSA4a2/token-error-non-renewable-no-retry-1
  it 'RSA4a2 - Server token error with non-renewable token does not retry' do
    connection_attempt_count = 0

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: lambda do |conn|
        connection_attempt_count += 1
        conn.respond_with_success
        # Always respond with token error
        conn.send_to_client_and_close(
          action: :error,
          error: { code: 40140, status_code: 401, message: 'Token error' }
        )
      end
    )

    # Client with token only — no means to renew
    client = realtime_client(mock_ws, token: 'non-renewable-token', auto_connect: false, use_binary_protocol: false)

    in_background { client.connect }

    await_state(client.connection, :failed, timeout: 5)

    # Only one connection attempt was made (no retry)
    expect(connection_attempt_count).to eq(1)

    # Connection is in FAILED state
    expect(client.connection.state).to eq(:failed)

    # Error code is 40171
    expect(client.connection.error_reason).not_to be_nil
    expect(client.connection.error_reason.code).to eq(40171)

    close_client(client)
  end
end
