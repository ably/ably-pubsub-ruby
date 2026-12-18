# frozen_string_literal: true

require 'uri'
require 'uts/helpers/wire'
require 'uts/helpers/mock_http'

module UTS
  # The mock WebSocket of uts/realtime/unit/helpers/mock_websocket.md.
  #
  # A realtime client reaches it through the private +:transport_factory+ client option,
  # which {UTS::Helpers#realtime_client} sets to {#transport_factory}. The client calls
  # +transport_factory.connect(url, listener)+ on its IO thread for each connection
  # attempt; see "The transport seam" in spec/uts/README.md for the contract.
  #
  # Each attempt becomes a {MockConnection}. It is offered to +on_connection_attempt+;
  # one the handler leaves unanswered waits to be collected by {#await_connection_attempt}.
  # Every protocol message the client sends is decoded into a {Wire::Message}, recorded,
  # and offered to +on_message_from_client+ (and the raw frame to +on_text_data_frame+ or
  # +on_binary_data_frame+). Handlers run on the client's IO thread, so they must not
  # block: they may answer, send to the client and record, as the specifications' do.
  #
  # Like the real service, the mock answers the client's CLOSE with CLOSED, unless the
  # test's +on_message_from_client+ handler sends something in reply itself or the mock
  # is built with +answer_close: false+ (to test RTN12b's timeout, say). The
  # specifications' mocks rarely answer CLOSE, yet many of them close the client and
  # wait for CLOSED.
  class MockWebSocket
    # How long an await waits before failing the test, in seconds. A guard against a
    # test that hangs, not a delay any test relies on.
    AWAIT_TIMEOUT = 5

    Event = Struct.new(:type, :timestamp, :data)
    ClientCloseEvent = Struct.new(:code, :reason)

    attr_accessor :on_connection_attempt, :on_message_from_client, :on_text_data_frame, :on_binary_data_frame,
                  :answer_close

    def initialize(on_connection_attempt: nil, on_message_from_client: nil, on_text_data_frame: nil,
                   on_binary_data_frame: nil, answer_close: true)
      @answer_close = answer_close
      @on_connection_attempt = on_connection_attempt
      @on_message_from_client = on_message_from_client
      @on_text_data_frame = on_text_data_frame
      @on_binary_data_frame = on_binary_data_frame
      @mutex = Mutex.new
      @condition = ConditionVariable.new
      reset
    end

    # The value to pass as a client's +:transport_factory+ option.
    def transport_factory
      @transport_factory ||= Factory.new(self)
    end

    # Every recorded {Event}, oldest first. Each +type+ is one of +:connection_attempt+,
    # +:connection_success+, +:connection_failure+, +:message_from_client+,
    # +:message_to_client+, +:ping_frame+, +:server_disconnect+ and +:client_close+.
    def events
      @mutex.synchronize { @events.dup }
    end

    # Every connection attempt, oldest first.
    def connection_attempts
      @mutex.synchronize { @connection_attempts.dup }
    end
    alias connect_attempts connection_attempts

    def last_connect_url
      connection_attempts.last&.url
    end

    # Every protocol message the client has sent, on any connection, oldest first.
    def messages_from_client
      events.select { |event| event.type == :message_from_client }.map(&:data)
    end

    # The most recent connection that was answered with success and is still open, or
    # failing that the most recent one answered with success.
    def active_connection
      @mutex.synchronize do
        opened = @connection_attempts.select(&:opened?)
        opened.reverse.find(&:open?) || opened.last
      end
    end

    # The specification's +mock_ws.send_to_client(message)+: sends on {#active_connection}.
    def send_to_client(message)
      require_active_connection.send_to_client(message)
    end

    def send_to_client_and_close(message)
      require_active_connection.send_to_client_and_close(message)
    end

    def simulate_disconnect(error = nil)
      require_active_connection.simulate_disconnect(error)
    end

    def send_ping_frame
      require_active_connection.send_ping_frame
    end

    # Waits for a connection attempt that no handler answered, and returns it.
    def await_connection_attempt(timeout: AWAIT_TIMEOUT)
      take('connection attempt', timeout) { @unanswered_connections.shift }
    end

    # Waits for the oldest message from the client that no earlier await has returned,
    # and returns it. With +action:+, only a message with that action counts; others
    # stay unreturned.
    def await_next_message_from_client(timeout: AWAIT_TIMEOUT, action: nil)
      take(action ? "#{action} message from the client" : 'message from the client', timeout) do
        index = @unreturned_messages.index { |message| action.nil? || message.action == action }
        @unreturned_messages.delete_at(index) if index
      end
    end
    alias await_client_message await_next_message_from_client

    # Waits until the client closes a connection that no earlier await has reported,
    # and returns its {ClientCloseEvent}.
    def await_client_close(timeout: AWAIT_TIMEOUT)
      take('client close', timeout) { @unreturned_closes.shift }
    end

    def reset
      @mutex.synchronize do
        @events = []
        @connection_attempts = []
        @unanswered_connections = []
        @unreturned_messages = []
        @unreturned_closes = []
      end
    end

    # @api private
    def record(type, data = nil)
      @mutex.synchronize do
        @events << Event.new(type, Time.now, data)
        @unreturned_messages << data if type == :message_from_client
        @unreturned_closes << data if type == :client_close
        @condition.broadcast
      end
    end

    # @api private: called by {Factory} on the client's IO thread.
    def connection_attempted(url, listener)
      connection = MockConnection.new(self, url, listener)
      @mutex.synchronize { @connection_attempts << connection }
      record(:connection_attempt, connection)
      on_connection_attempt&.call(connection)
      return if connection.answered?

      @mutex.synchronize do
        @unanswered_connections << connection
        @condition.broadcast
      end
    end

    # @api private: called by {MockConnection::Transport} on the client's IO thread.
    def frame_from_client(connection, data, binary)
      message = Wire.decode(data, binary)
      record(:message_from_client, message)
      binary ? on_binary_data_frame&.call(data) : on_text_data_frame&.call(data)
      sent_before = connection.sent_count
      on_message_from_client&.call(message)
      return unless message.action == :close && answer_close && connection.sent_count == sent_before

      connection.send_to_client(action: :closed)
    end

    private

    def require_active_connection
      active_connection or raise 'MockWebSocket: no connection has been answered with success'
    end

    def take(what, timeout)
      deadline = monotonic_now + timeout
      @mutex.synchronize do
        loop do
          item = yield
          return item if item

          remaining = deadline - monotonic_now
          raise "MockWebSocket: no #{what} within #{timeout}s" if remaining <= 0

          @condition.wait(@mutex, remaining)
        end
      end
    end

    def monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    # What the client holds as +transport_factory+.
    class Factory
      def initialize(mock)
        @mock = mock
      end

      # Starts a connection attempt and returns at once. The outcome reaches +listener+.
      def connect(url, listener)
        @mock.connection_attempted(url, listener)
        nil
      end
    end

    # One connection attempt: the specification's PendingConnection, and once answered
    # with success, the connection the test sends on.
    class MockConnection
      attr_reader :url, :protocol, :timestamp, :transport, :sent_count

      def initialize(mock, url, listener)
        @mock = mock
        @url = MockHttpClient::RecordedUrl.new(URI(url))
        @format = @url.query_params['format'] == 'msgpack' ? :msgpack : :json
        @protocol = @format == :msgpack ? 'application/x-msgpack' : 'application/json'
        @listener = listener
        @timestamp = Time.now
        @state = :pending
        @sent_count = 0
        @mutex = Mutex.new
        @transport = Transport.new(self)
      end

      def answered?
        @state != :pending
      end

      # Answered with success, whether or not it has closed since.
      def opened?
        %i[open closed].include?(@state) && @opened
      end

      def open?
        @state == :open
      end

      def closed?
        @state == :closed
      end

      # Opens the connection and, if +connected_message+ is given, sends it. Without one
      # the connection is open but the client has heard nothing.
      def respond_with_success(connected_message = nil)
        answer(:open) do
          @opened = true
          @mock.record(:connection_success, self)
          @listener.on_open(@transport)
        end
        send_to_client(connected_message) if connected_message
      end

      # The connection opens, the server sends +error_message+ and, unless +then_close+ is
      # false, closes the connection. The message may also be given as keywords:
      # +respond_with_error(action: :error, error: {...})+.
      def respond_with_error(error_message = nil, then_close: true, **fields)
        error_message ||= fields
        respond_with_success
        then_close ? send_to_client_and_close(error_message) : send_to_client(error_message)
      end

      def respond_with_refused
        fail_with(Errno::ECONNREFUSED.new('MockWebSocket: connection refused'))
      end

      def respond_with_dns_error
        fail_with(SocketError.new('MockWebSocket: getaddrinfo: nodename nor servname provided, or not known'))
      end

      # The attempt never completes: the client hears nothing, so only its own timer ends
      # the attempt.
      def respond_with_timeout
        answer(:timed_out) { @mock.record(:connection_failure, :timeout) }
      end

      # Sends a protocol message. +message+ is a Hash for {Wire.protocol_message}: a
      # symbol +action+ and snake_case field names. Sending on a closed connection does
      # nothing, as a real server's late frame would never arrive.
      def send_to_client(message)
        send_wire(Wire.protocol_message(message))
      end

      # Sends a Hash exactly as given (String keys, numeric action), with no renaming.
      def send_to_client_raw(wire)
        send_wire(wire)
      end

      def send_to_client_and_close(message)
        send_to_client(message)
        close_from_server
      end

      # The transport fails without a message from the server.
      def simulate_disconnect(error = nil)
        reason = error.respond_to?(:message) ? error.message : error&.to_s
        server_close(1006, reason)
      end

      # The server closes the connection cleanly.
      def close_from_server(code = 1000, reason = nil)
        server_close(code, reason)
      end
      alias close close_from_server

      def send_ping_frame
        return unless open?

        @mock.record(:ping_frame)
        @listener.on_ping
      end

      # @api private: the client sent a frame.
      def frame_from_client(data, binary)
        return unless open?

        @mock.frame_from_client(self, data, binary)
      end

      # @api private: the client closed the connection.
      def client_close(code, reason)
        @mutex.synchronize do
          return unless @state == :open

          @state = :closed
        end
        @mock.record(:client_close, ClientCloseEvent.new(code, reason))
        @listener.on_close(code, reason)
      end

      def inspect
        "#<#{self.class.name} #{@state} #{url}>"
      end

      private

      def answer(state)
        @mutex.synchronize do
          raise "MockWebSocket: connection attempt already answered (#{@state})" if answered?

          @state = state
        end
        yield
      end

      def fail_with(error)
        answer(:failed) do
          @mock.record(:connection_failure, error)
          @listener.on_error(error)
        end
      end

      def send_wire(wire)
        return unless open?

        @sent_count += 1
        @mock.record(:message_to_client, Wire::Message.new(wire))
        data, binary = Wire.encode(wire, @format)
        @listener.on_frame(data, binary)
      end

      def server_close(code, reason)
        @mutex.synchronize do
          return unless @state == :open

          @state = :closed
        end
        @mock.record(:server_disconnect, reason)
        @listener.on_close(code, reason)
      end

      # What the client holds once the connection opens.
      class Transport
        def initialize(connection)
          @connection = connection
        end

        def send_frame(data, binary: false)
          @connection.frame_from_client(data, binary)
          nil
        end

        def close(code = 1000, reason = nil)
          @connection.client_close(code, reason)
          nil
        end
      end
    end
  end
end
