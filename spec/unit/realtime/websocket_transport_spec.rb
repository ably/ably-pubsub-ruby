# frozen_string_literal: true

# Tests the realtime client's WebSocket transport against a WebSocket server running in
# this process. Independent of spec/spec_helper.rb.

require 'ably'
require 'ably/pubsub/realtime/websocket_transport'
require 'openssl'
require 'socket'
require 'websocket/driver'

module WebsocketTransportSpec
  # How long a test waits for something before failing, in seconds.
  WAIT = 5

  def self.monotonic_now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # Items recorded on any thread, for a test to take in order.
  class Events
    def initialize
      @items = []
      @taken = 0
      @mutex = Mutex.new
      @condition = ConditionVariable.new
    end

    def <<(item)
      @mutex.synchronize do
        @items << item
        @condition.broadcast
      end
      self
    end

    def to_a
      @mutex.synchronize { @items.dup }
    end

    # Items no call to {#next} has returned yet.
    def untaken
      @mutex.synchronize { @items.drop(@taken) }
    end

    # Waits for the oldest item no earlier call returned, and returns it.
    def next(timeout: WAIT)
      deadline = WebsocketTransportSpec.monotonic_now + timeout
      @mutex.synchronize do
        while @items.length <= @taken
          remaining = deadline - WebsocketTransportSpec.monotonic_now
          raise "nothing within #{timeout}s; had #{@items.inspect}" if remaining <= 0

          @condition.wait(@mutex, remaining)
        end
        @taken += 1
        @items[@taken - 1]
      end
    end
  end

  # Stands in for the client's listener, recording every call.
  class Listener
    attr_reader :events

    def initialize
      @events = Events.new
    end

    def on_open(transport)
      events << [:open, transport]
    end

    def on_frame(data, binary)
      events << [:frame, data, binary]
    end

    def on_ping
      events << [:ping]
    end

    def on_close(code, reason)
      events << [:close, code, reason]
    end

    def on_error(error)
      events << [:error, error]
    end
  end

  class Logger
    attr_reader :lines

    def initialize
      @lines = Events.new
    end

    %i[debug info warn error].each do |level|
      define_method(level) { |&block| lines << "#{level}: #{block.call}" }
    end
  end

  # A WebSocket server on 127.0.0.1, on a port of its own.
  class Server
    attr_reader :port

    # @param handshake [Symbol] +:accept+ the upgrade, +:refuse+ it with 401, or +:hang+,
    #   never answering it
    # @param ssl_context [OpenSSL::SSL::SSLContext, nil] serves TLS when given
    def initialize(handshake: :accept, ssl_context: nil)
      @handshake = handshake
      @ssl_context = ssl_context
      @tcp_server = TCPServer.new('127.0.0.1', 0)
      @port = @tcp_server.addr[1]
      @connections = Events.new
      @threads = []
      @accept_thread = Thread.new { accept_connections }
    end

    # Waits for the next connection to arrive, and returns its {ServerConnection}.
    def next_connection
      @connections.next
    end

    def stop
      @tcp_server.close
      @connections.to_a.each(&:drop)
      ([@accept_thread] + @threads).each { |thread| thread.join(1) || thread.kill }
    end

    private

    def accept_connections
      loop do
        socket = @tcp_server.accept
        @threads << Thread.new { serve(socket) }
      end
    rescue IOError, SystemCallError
      nil
    end

    def serve(socket)
      socket = accept_tls(socket) if @ssl_context
      connection = ServerConnection.new(socket, @handshake)
      @connections << connection
      connection.run
    rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
      socket.close
    end

    def accept_tls(socket)
      ssl = OpenSSL::SSL::SSLSocket.new(socket, @ssl_context)
      ssl.sync_close = true
      ssl.accept
      ssl
    end
  end

  # One connection to {Server}. Its +events+ are +[:request, env]+ for the upgrade
  # request, +[:message, data]+, +[:pong, data]+, +[:close, code, reason]+ for the closing
  # handshake, and +[:eof]+ once the socket is closed, from either end.
  class ServerConnection
    attr_reader :events

    def initialize(socket, handshake)
      @socket = socket
      @handshake = handshake
      @mutex = Mutex.new
      @events = Events.new
      @driver = WebSocket::Driver.server(self)
      @driver.on(:connect) { |_event| upgrade_requested }
      @driver.on(:message) { |event| events << [:message, event.data] }
      @driver.on(:pong) { |event| events << [:pong, event.data] }
      @driver.on(:close) do |event|
        events << [:close, event.code, event.reason]
        @socket.close
      end
    end

    def run
      loop do
        data = @socket.readpartial(4096)
        @mutex.synchronize { @driver.parse(data) unless @deaf }
      end
    rescue EOFError, IOError, SystemCallError, OpenSSL::SSL::SSLError
      events << [:eof]
    end

    # websocket-driver writes through this.
    def write(data)
      @socket.write(data)
    rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
      nil
    end

    def send_text(text)
      @mutex.synchronize { @driver.text(text) }
    end

    def send_binary(bytes)
      @mutex.synchronize { @driver.binary(bytes) }
    end

    def ping(payload)
      @mutex.synchronize { @driver.ping(payload) }
    end

    # Starts the closing handshake.
    def close(code, reason = nil)
      @mutex.synchronize { @driver.close(reason, code) }
    end

    # Ignores every frame from now on, so the client's close frame goes unanswered.
    def deafen
      @deaf = true
    end

    # Closes the TCP connection without a close frame; with +reset+, with a TCP RST.
    def drop(reset: false)
      @socket.to_io.setsockopt(Socket::Option.linger(true, 0)) if reset
      @socket.close
    rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
      nil
    end

    private

    def upgrade_requested
      events << [:request, @driver.env]
      case @handshake
      when :accept
        @driver.start
      when :refuse
        body = 'Unauthorized'
        @socket.write("HTTP/1.1 401 Unauthorized\r\nContent-Type: text/plain\r\n" \
                      "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
        @socket.close
      end
    end
  end

  # A self-signed certificate for +localhost+ alone, and what trusts it.
  module Tls
    def self.key
      @key ||= OpenSSL::PKey::RSA.new(2048)
    end

    def self.certificate
      @certificate ||= OpenSSL::X509::Certificate.new.tap do |cert|
        cert.version = 2
        cert.serial = 1
        cert.subject = cert.issuer = OpenSSL::X509::Name.parse('/CN=localhost')
        cert.public_key = key.public_key
        cert.not_before = Time.now - 60
        cert.not_after = Time.now + 3600
        extensions = OpenSSL::X509::ExtensionFactory.new(cert, cert)
        cert.add_extension(extensions.create_extension('basicConstraints', 'CA:TRUE', true))
        cert.add_extension(extensions.create_extension('subjectAltName', 'DNS:localhost'))
        cert.sign(key, OpenSSL::Digest.new('SHA256'))
      end
    end

    def self.cert_store
      OpenSSL::X509::Store.new.tap { |store| store.add_cert(certificate) }
    end

    # Records the SNI host name each client sends in +server_names+.
    def self.server_context(server_names)
      OpenSSL::SSL::SSLContext.new.tap do |context|
        context.cert = certificate
        context.key = key
        context.servername_cb = lambda do |(_socket, name)|
          server_names << name
          nil
        end
      end
    end
  end
end

RSpec.describe Ably::PubSub::Realtime::WebsocketTransport do
  let(:factory_options) { {} }
  let(:factory) { described_class.new(**factory_options) }
  let(:listener) { WebsocketTransportSpec::Listener.new }
  let(:query) { 'key=appId.keyId:keySecret&format=json&v=5&heartbeats=true' }

  before do
    @servers = []
    @handles = []
    @threads_before = Thread.list
  end

  after do
    @handles.each(&:abort)
    @servers.each(&:stop)
    await_transport_threads_ended
  end

  def start_server(**options)
    WebsocketTransportSpec::Server.new(**options).tap { |server| @servers << server }
  end

  def url_for(server, scheme: 'ws', host: '127.0.0.1')
    "#{scheme}://#{host}:#{server.port}/?#{query}"
  end

  def connect(url)
    factory.connect(url, listener).tap { |handle| @handles << handle }
  end

  def next_event
    listener.events.next
  end

  # Connects to +server+ and waits for both ends to open. Returns the transport and the
  # server's end of the connection.
  def open_connection(server, url = url_for(server))
    handle = connect(url)
    event = next_event
    expect(event.first).to eq(:open), "expected on_open, got #{event.inspect}"
    expect(event[1]).to equal(handle)
    connection = server.next_connection
    expect(connection.events.next.first).to eq(:request)
    [handle, connection]
  end

  def transport_threads
    (Thread.list - @threads_before).select { |thread| thread.alive? && thread.name == 'ably-transport' }
  end

  def await_transport_threads_ended(timeout: 2)
    deadline = WebsocketTransportSpec.monotonic_now + timeout
    sleep 0.01 until transport_threads.empty? || WebsocketTransportSpec.monotonic_now > deadline
    expect(transport_threads).to be_empty, 'expected every ably-transport thread to have ended'
  end

  def expect_no_more_events
    await_transport_threads_ended
    expect(listener.events.untaken).to be_empty
  end

  def unused_port
    server = TCPServer.new('127.0.0.1', 0)
    server.addr[1].tap { server.close }
  end

  def monotonic_now
    WebsocketTransportSpec.monotonic_now
  end

  context 'once open' do
    let(:server) { start_server }

    it 'sends the URL path and query string in the upgrade request, on a thread named ably-transport' do
      connect(url_for(server))
      connection = server.next_connection
      _, env = connection.events.next
      expect(env['PATH_INFO']).to eq('/')
      expect(env['QUERY_STRING']).to eq(query)
      expect(env['HTTP_HOST']).to eq("127.0.0.1:#{server.port}")
      expect(transport_threads.length).to eq(1)
      expect(next_event.first).to eq(:open)
    end

    it 'exchanges text frames: UTF-8 Strings, not binary' do
      transport, connection = open_connection(server)

      connection.send_text('{"action":4,"name":"héllo"}')
      _, data, binary = next_event
      expect(data).to eq('{"action":4,"name":"héllo"}')
      expect(data.encoding).to eq(Encoding::UTF_8)
      expect(binary).to be(false)

      transport.send_frame('{"action":7}')
      _, received = connection.events.next
      expect(received).to eq('{"action":7}')
      expect(received.encoding).to eq(Encoding::UTF_8)
    end

    it 'exchanges binary frames: ASCII-8BIT Strings' do
      transport, connection = open_connection(server)
      bytes = "\x81\xA6action\x04\xFF".b

      connection.send_binary(bytes)
      _, data, binary = next_event
      expect(data).to eq(bytes)
      expect(data.encoding).to eq(Encoding::ASCII_8BIT)
      expect(binary).to be(true)

      transport.send_frame(bytes, binary: true)
      _, received = connection.events.next
      expect(received).to eq(bytes)
      expect(received.encoding).to eq(Encoding::ASCII_8BIT)
    end

    it 'reports a ping frame with on_ping, once it has answered with a pong' do
      _, connection = open_connection(server)

      connection.ping('heartbeat')
      expect(next_event).to eq([:ping])
      expect(connection.events.next).to eq([:pong, 'heartbeat'])
    end

    it 'reports the server closing the connection with its code and reason, then ends its thread' do
      _, connection = open_connection(server)

      connection.close(4000, 'going away')
      expect(next_event).to eq([:close, 4000, 'going away'])
      expect(connection.events.next).to eq([:close, 4000, 'going away'])
      expect_no_more_events
    end

    it 'reports a close frame without a reason with a nil reason' do
      _, connection = open_connection(server)

      connection.close(1000)
      expect(next_event).to eq([:close, 1000, nil])
      expect_no_more_events
    end

    it 'reports the connection dropping without a close frame with 1006' do
      _, connection = open_connection(server)

      connection.drop
      _, code, reason = next_event
      expect(code).to eq(1006)
      expect(reason).to match(/without a close frame/)
      expect_no_more_events
    end

    it 'reports the connection being reset with 1006' do
      _, connection = open_connection(server)

      connection.drop(reset: true)
      _, code, reason = next_event
      expect(code).to eq(1006)
      expect(reason).to be_a(String)
      expect_no_more_events
    end

    describe '#close' do
      it 'sends a close frame and reports on_close at once; later sends do nothing' do
        transport, connection = open_connection(server)

        transport.close(1000, 'client closing')
        expect(listener.events.to_a.last).to eq([:close, 1000, 'client closing']) # already, from inside #close
        expect(next_event).to eq([:close, 1000, 'client closing'])
        expect(connection.events.next).to eq([:close, 1000, 'client closing'])

        expect(transport.send_frame('{"action":7}')).to be_nil
        expect(connection.events.next).to eq([:eof])
        expect(connection.events.untaken).to be_empty
        expect_no_more_events
      end

      context 'when the server never answers the close frame' do
        let(:factory_options) { { close_timeout: 0.3 } }

        it 'does not report frames that arrive meanwhile' do
          transport, connection = open_connection(server)
          connection.deafen

          transport.close
          connection.send_text('late')
          expect(next_event).to eq([:close, 1000, nil])
          expect(connection.events.next).to eq([:eof])
          expect_no_more_events
        end

        it 'drops the TCP connection after the close timeout' do
          transport, connection = open_connection(server)
          connection.deafen

          closed_at = monotonic_now
          transport.close
          expect(next_event).to eq([:close, 1000, nil])
          expect(connection.events.next).to eq([:eof])
          expect(monotonic_now - closed_at).to be >= 0.25
          expect_no_more_events
        end
      end
    end

    describe '#abort' do
      it 'drops the connection without a close frame and reports nothing' do
        transport, connection = open_connection(server)

        transport.abort
        expect(connection.events.next).to eq([:eof])
        expect_no_more_events
      end
    end
  end

  context 'when the attempt fails' do
    it 'reports a refused connection with Errno::ECONNREFUSED' do
      connect("ws://127.0.0.1:#{unused_port}/?#{query}")
      _, error = next_event
      expect(error).to be_a(Errno::ECONNREFUSED)
      expect_no_more_events
    end

    it 'reports a host that does not resolve with SocketError' do
      connect("wss://nonexistent.invalid/?#{query}")
      _, error = next_event(timeout: 15)
      expect(error).to be_a(SocketError)
      expect_no_more_events
    end

    it 'reports an upgrade refused with HTTP 401 with a HandshakeError carrying the status' do
      server = start_server(handshake: :refuse)
      connect(url_for(server))
      type, error = next_event
      expect(type).to eq(:error)
      expect(error).to be_a(described_class::HandshakeError)
      expect(error).to be_a(WebSocket::Driver::ProtocolError)
      expect(error.status).to eq(401)
      expect(error.message).to match(/401/)
      expect_no_more_events
    end

    it 'reports a URL that is not ws or wss with WebSocket::Driver::URIError' do
      connect("http://127.0.0.1:#{unused_port}/")
      _, error = next_event
      expect(error).to be_a(WebSocket::Driver::URIError)
      expect_no_more_events
    end

    def next_event(timeout: WebsocketTransportSpec::WAIT)
      listener.events.next(timeout: timeout)
    end
  end

  context 'when the attempt hangs' do
    it 'reports nothing; #abort ends the thread and drops the TCP connection' do
      server = start_server(handshake: :hang)
      handle = connect(url_for(server))
      connection = server.next_connection
      expect(connection.events.next.first).to eq(:request)
      expect(transport_threads.length).to eq(1)

      handle.abort
      expect(connection.events.next).to eq([:eof])
      expect_no_more_events
    end

    it 'reports nothing; #close gives up on it as #abort does' do
      server = start_server(handshake: :hang)
      handle = connect(url_for(server))
      connection = server.next_connection
      expect(connection.events.next.first).to eq(:request)

      handle.close
      expect(connection.events.next).to eq([:eof])
      expect_no_more_events
    end

    it 'returns from #connect at once, and #abort kills a thread still opening the TCP connection' do
      blocked = WebsocketTransportSpec::Events.new
      allow(Socket).to receive(:tcp) do
        blocked << true
        sleep
      end

      started = monotonic_now
      handle = connect("ws://192.0.2.1/?#{query}")
      expect(monotonic_now - started).to be < 0.5
      blocked.next

      handle.abort
      expect_no_more_events
    end
  end

  context 'over TLS' do
    let(:server_names) { [] }
    let(:server) { start_server(ssl_context: WebsocketTransportSpec::Tls.server_context(server_names)) }

    context 'with a certificate the store trusts' do
      let(:factory_options) { { cert_store: WebsocketTransportSpec::Tls.cert_store } }

      it 'opens, sending the host name for SNI, and exchanges frames' do
        transport, connection = open_connection(server, url_for(server, scheme: 'wss', host: 'localhost'))
        expect(server_names).to eq(['localhost'])

        connection.send_text('{"action":4}')
        expect(next_event).to eq([:frame, '{"action":4}', false])
        transport.send_frame('{"action":7}')
        expect(connection.events.next).to eq([:message, '{"action":7}'])

        transport.close
        expect(next_event).to eq([:close, 1000, nil])
        expect(connection.events.next).to eq([:close, 1000, ''])
        expect_no_more_events
      end

      it 'reports a certificate for another host with OpenSSL::SSL::SSLError' do
        connect(url_for(server, scheme: 'wss', host: '127.0.0.1'))
        _, error = next_event
        expect(error).to be_a(OpenSSL::SSL::SSLError)
        expect(error.message).to match(/does not match|hostname/)
        expect_no_more_events
      end
    end

    it 'reports a certificate the default store does not trust with OpenSSL::SSL::SSLError' do
      connect(url_for(server, scheme: 'wss', host: 'localhost'))
      _, error = next_event
      expect(error).to be_a(OpenSSL::SSL::SSLError)
      expect(error.message).to match(/certificate verify failed/)
      expect_no_more_events
    end
  end

  context 'with a logger' do
    let(:logger) { WebsocketTransportSpec::Logger.new }
    let(:factory_options) { { logger: logger } }

    it 'logs at debug level, without the query string and its credentials' do
      server = start_server
      transport, = open_connection(server)
      transport.close
      await_transport_threads_ended

      lines = logger.lines.to_a
      expect(lines).to include("debug: WebsocketTransport: connecting to ws://127.0.0.1:#{server.port}")
      expect(lines).to all(start_with('debug: '))
      expect(lines.join("\n")).not_to include('keySecret')
    end
  end
end
