# frozen_string_literal: true

require 'timeout'
require 'uts/helpers/mock_websocket'
require 'uts/helpers/fake_clock'

module UTS
  # Helpers for tests derived from uts/realtime. See "The realtime tier" in
  # spec/uts/README.md, which also sets out the seams the realtime client provides for
  # them: +:transport_factory+, +:clock+ and +Client#wait_until_idle+.
  module Realtime
    # How long an await waits before failing the test, in seconds. A guard against a test
    # that hangs, never a delay a test relies on.
    AWAIT_TIMEOUT = 5

    # How long one example may run before it fails, in seconds: a blocking call the client
    # never completes fails its test rather than hanging the suite. Proxy examples get
    # {Proxy::EXAMPLE_TIMEOUT}.
    EXAMPLE_TIMEOUT = 20

    # Raised in an example that ran past {EXAMPLE_TIMEOUT}.
    class ExampleTimeout < StandardError; end

    # The log level a test's clients get unless it passes one: UTS_LOG_LEVEL=debug shows
    # their log, for debugging a test. Off by default.
    def self.log_level
      ENV.fetch('UTS_LOG_LEVEL', 'none').to_sym
    end

    # The realtime tier runs once the threaded client provides the seam it needs to
    # process pending events. Until then its tests are pending, not failing.
    def self.client_available?
      client = Ably::PubSub::Realtime::Client
      client.method_defined?(:wait_until_idle) || client.private_method_defined?(:wait_until_idle)
    end

    def self.configure(config)
      config.before(:example, file_path: %r{spec/uts/realtime/}) do
        skip 'the threaded realtime client (3.0) is not implemented yet' unless Realtime.client_available?
      end

      config.around(:example, file_path: %r{spec/uts/realtime/}) do |example|
        limit = example.metadata[:file_path].include?('/proxy/') ? Proxy::EXAMPLE_TIMEOUT : EXAMPLE_TIMEOUT
        Timeout.timeout(limit, ExampleTimeout, "example ran past #{limit}s") { example.run }
      end

      config.after(:example, file_path: %r{spec/uts/}) do
        uts_realtime_teardown
      end
    end
  end

  module Helpers
    # The specification's +install_mock(mock_ws)+ followed by
    # +Realtime(options: ClientOptions(...))+: a realtime client whose every connection
    # attempt is served by +mock_ws+, whose every HTTP request (authUrl, REST-style calls,
    # the connectivity check) is served by +mock_http+ if one is given, and whose clock is
    # the test's (see {#enable_fake_timers}).
    #
    # Without +mock_ws+, connection attempts are left unanswered. Without +mock_http+,
    # the connectivity check (RTN17j) finds the internet up, as it would on a developer's
    # machine, and every other HTTP connection is refused.
    #
    # Options are the library's own, snake_case. +auto_connect+ keeps the library's
    # default (true) unless the test passes it. The key defaults to {DEFAULT_KEY} unless
    # another credential is given; logging is off unless the test passes +logger+ or
    # +log_level+. The integration tier uses {#sandbox_realtime_client} instead.
    def realtime_client(mock_ws = nil, mock_http: nil, **options)
      credentials = %i[key token token_details auth_callback auth_url]
      options = { key: DEFAULT_KEY }.merge(options) unless credentials.any? { |name| options.key?(name) }
      options = { log_level: Realtime.log_level }.merge(options) unless options.key?(:logger) || options.key?(:log_level)
      # A unit test never reaches the network: without a mock, connection attempts wait
      # unanswered and HTTP connections are refused.
      mock_ws ||= UTS::MockWebSocket.new
      mock_http ||= offline_mock_http
      options = options.merge(
        transport_factory: mock_ws.transport_factory,
        http_adapter: mock_http.adapter,
        clock: uts_clock
      )
      uts_clock.on_settle ||= -> { process_pending_events }
      track_realtime_client(Ably::PubSub::Server.create_realtime_client(options))
    end

    # A realtime client against the sandbox, for the integration tier: the real transport
    # and clock, and the sandbox endpoint. Pass +key+ first, or other credentials as
    # options. The client is closed when the test ends.
    def sandbox_realtime_client(key = nil, **options)
      options = { key: key }.merge(options) if key
      options = { log_level: Realtime.log_level }.merge(options) unless options.key?(:logger) || options.key?(:log_level)
      track_realtime_client(Ably::PubSub::Server.create_realtime_client({ endpoint: Sandbox.endpoint }.merge(options)))
    end

    # The HTTP a unit test gets when it gives no MockHttpClient: the default connectivity
    # check URL answers "yes", and every other connection is refused.
    def offline_mock_http
      UTS::MockHttpClient.new(
        on_connection_attempt: lambda do |conn|
          conn.host == 'internet-up.ably-realtime.com' ? conn.respond_with_success : conn.respond_with_refused
        end,
        on_request: ->(req) { req.respond_with(200, 'yes', 'Content-Type' => 'text/plain') }
      )
    end

    # The specification's +process_pending_events()+: waits until every realtime client
    # the test built has nothing left to do (no queued command, IO work or callback).
    def process_pending_events
      uts_realtime_clients.each { |client| client.__send__(:wait_until_idle, timeout: Realtime::AWAIT_TIMEOUT) }
    end

    # The specification's +AWAIT_STATE target.state == State.x+ (or +... OR ...+): waits
    # until +target.state+ is one of +states+. +target+ is a connection, a channel or
    # anything else with a +state+. Pending events are processed first, so listeners have
    # run by the time it returns.
    def await_state(target, *states, timeout: Realtime::AWAIT_TIMEOUT)
      raise ArgumentError, 'await_state needs a state' if states.empty?

      await_condition("#{target.class.name.split('::').last} state #{states.join(' or ')}", timeout: timeout) do
        states.any? { |state| target.state == state }
      end
    rescue RSpec::Expectations::ExpectationNotMetError => e
      raise e.class, "#{e.message} (state is #{target.state.inspect})"
    end

    # Waits until the block returns a truthy value, processing pending events between
    # checks, and returns that value. For the specifications' +AWAIT_STATE+ on anything
    # that isn't a +state+, and +AWAIT condition+ in general.
    def await_condition(description = 'condition', timeout: Realtime::AWAIT_TIMEOUT)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      loop do
        process_pending_events if uts_realtime_clients.any?
        result = yield
        return result if result

        if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          raise RSpec::Expectations::ExpectationNotMetError, "timed out after #{timeout}s waiting for #{description}"
        end

        Thread.pass
        sleep 0.001
      end
    end

    # The specifications' +CLOSE_CLIENT(client)+: closes the client and waits until it's
    # CLOSED, or FAILED. The mock WebSocket answers CLOSE (see {UTS::MockWebSocket}).
    def close_client(client, timeout: Realtime::AWAIT_TIMEOUT)
      connection = client.connection
      return if %i[closed failed].any? { |state| connection.state == state }

      closer = in_background { client.close }
      await_state(connection, :closed, :failed, timeout: timeout)
      closer.join(timeout)
    end

    # Waits until +changes+ (from {#record_state_changes}) holds a change to +state+. For a
    # state the client passes straight through, such as the DISCONNECTED before an
    # immediate reconnect (RTN15a), which {#await_state} can miss.
    def await_state_change(changes, state, timeout: Realtime::AWAIT_TIMEOUT)
      await_condition("a state change to #{state}", timeout: timeout) do
        changes.any? { |change| change.current == state }
      end
    end

    # Waits until a thread from {#in_background} has blocked or finished, then processes
    # pending events. {#in_background} already waits for this when it starts the thread;
    # this is for a later point, such as after the test has answered a first call.
    def await_blocked(thread)
      process_pending_events
      await_condition('the background call to block') { thread.status == 'sleep' || !thread.alive? }
    end

    # TR3: the bit each ProtocolMessage flag sets.
    PROTOCOL_FLAGS = {
      has_presence: 0, has_backlog: 1, resumed: 2, transient: 4, attach_resume: 5, has_objects: 7,
      presence: 16, publish: 17, subscribe: 18, message_subscribe: 18, presence_subscribe: 19,
      annotation_publish: 21, annotation_subscribe: 22, object_subscribe: 24, object_publish: 25
    }.freeze

    # The +flags+ value of a ProtocolMessage with the named TR3 flags set:
    # +attach_flags(:resumed, :has_presence)+.
    def attach_flags(*names)
      names.reduce(0) { |flags, name| flags | (1 << PROTOCOL_FLAGS.fetch(name)) }
    end

    # Records every state change +emitter+ (a connection or channel) emits, for the
    # specifications' record-and-verify pattern: returns the Array the changes are
    # appended to. Read it after {#await_state} or {#process_pending_events}.
    def record_state_changes(emitter)
      changes = []
      emitter.on { |change| changes << change }
      changes
    end

    # The ProtocolMessage templates of mock_websocket.md, as Hashes for
    # +send_to_client+. Each takes overrides in snake_case.
    def connected_message(connection_id: 'test-connection-id', connection_key: 'test-connection-key', client_id: nil,
                          connection_state_ttl: 120_000, max_idle_interval: 15_000, **fields)
      details = {
        connection_key: connection_key,
        client_id: client_id,
        connection_state_ttl: connection_state_ttl,
        max_idle_interval: max_idle_interval
      }.merge(fields.delete(:connection_details) || {}).compact
      { action: :connected, connection_id: connection_id, connection_details: details }.merge(fields)
    end

    def closed_message
      { action: :closed }
    end

    def disconnected_message(code: 80_003, message: 'Connection disconnected', **fields)
      { action: :disconnected, error: { code: code, message: message } }.merge(fields)
    end

    def error_message(code, message, **fields)
      { action: :error, error: { code: code, status_code: code / 100, message: message } }.merge(fields)
    end

    def heartbeat_message
      { action: :heartbeat }
    end

    def ping_message(id = nil)
      { action: :ping, id: id }.compact
    end

    # @api private
    def track_realtime_client(client)
      uts_realtime_clients << client
      client
    end

    # @api private
    def uts_realtime_clients
      @uts_realtime_clients ||= []
    end

    # @api private: closes every client the test left open, then stops their threads.
    def uts_realtime_teardown
      uts_realtime_clients.each do |client|
        close_client(client, timeout: 1)
      rescue StandardError, RSpec::Expectations::ExpectationNotMetError
        nil
      end
      @uts_clock&.stop
      # Anything still running would outlive the test and see the next test's mocks.
      Thread.list.each { |thread| thread.kill if thread.name.to_s.start_with?('ably-') }
    end
  end
end

# The specifications' +ASSERT list CONTAINS_IN_ORDER [a, b, c]+: the expected items appear
# in +list+ in that order, with anything else allowed before, between and after them.
# Items compare with +==+, so a recorded state compares equal to its symbol.
RSpec::Matchers.define :contain_in_order do |*expected|
  match do |actual|
    remaining = expected.dup
    actual.each { |item| remaining.shift if !remaining.empty? && item == remaining.first }
    remaining.empty?
  end

  failure_message do |actual|
    "expected #{actual.map { |item| item.respond_to?(:to_sym) ? item.to_sym : item }.inspect} " \
      "to contain #{expected.inspect} in that order"
  end
end
