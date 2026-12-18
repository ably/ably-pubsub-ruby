# frozen_string_literal: true

require 'monitor'
require 'openssl'
require 'socket'
require 'uri'
require 'websocket/driver'

module Ably
  module PubSub
    module Realtime
      # The realtime client's WebSocket transport, and its default +:transport_factory+.
      # "The transport seam" in spec/uts/README.md sets out the contract, which
      # spec/uts/helpers/mock_websocket.rb also implements.
      #
      # For each connection attempt the client's IO thread calls {#connect}, which returns a
      # {Connection} at once. The connection's own thread, named +ably-transport+, resolves
      # the host, opens the TCP connection (and TLS for +wss+), sends the WebSocket upgrade
      # request and then reads frames until the connection ends. The outcome reaches the
      # listener:
      #
      # - +on_open(transport)+ once the handshake completes. +transport+ is the {Connection}
      #   that {#connect} returned.
      # - +on_frame(data, binary)+ for each data frame: a UTF-8 String for a text frame, an
      #   ASCII-8BIT String for a binary one.
      # - +on_ping+ for each ping frame, once the pong is sent.
      # - +on_close(code, reason)+ once an opened connection ends, closed from either end:
      #   the close frame's code and reason (+nil+ when it had none), or 1006 when the
      #   connection dropped without a close frame.
      # - +on_error(error)+ when the attempt fails before it opens: the exception that ended
      #   it (+SocketError+ for DNS, +Errno::ECONNREFUSED+, +OpenSSL::SSL::SSLError+...), or a
      #   {HandshakeError} when the server refused the upgrade.
      #
      # An attempt reports +on_close+ or +on_error+ at most once, and nothing after it.
      # Listener methods run on the +ably-transport+ thread, or on the caller's thread from
      # inside {Connection#close} and {Connection#send_frame}, so they must only hand the
      # event on.
      #
      # An attempt that hangs reports nothing: the client gives up on it by calling
      # {Connection#abort} (or {Connection#close}) on the handle {#connect} returned, which
      # ends its thread.
      #
      # HTTP proxies are not supported.
      #
      # @api private
      class WebsocketTransport
        # The name of every connection's thread.
        THREAD_NAME = 'ably-transport'

        # How long to wait for the TCP connection to each of the host's addresses, in seconds.
        CONNECT_TIMEOUT = 10

        # How long {Connection#close} waits for the server's close frame before it drops the
        # TCP connection, in seconds.
        CLOSE_TIMEOUT = 2

        # The server answered the upgrade request with something other than a valid
        # 101 Switching Protocols response.
        class HandshakeError < WebSocket::Driver::ProtocolError
          # @return [Integer, nil] the response's HTTP status, if it had one
          attr_reader :status

          def initialize(message, status = nil)
            super(message)
            @status = status
          end
        end

        # @param logger [#debug, nil] receives debug messages, built in a block
        # @param connect_timeout [Numeric] see {CONNECT_TIMEOUT}
        # @param close_timeout [Numeric] see {CLOSE_TIMEOUT}
        # @param cert_store [OpenSSL::X509::Store, nil] the certificates a +wss+ server's
        #   certificate chain must lead to. Defaults to the system's; tests use their own.
        def initialize(logger: nil, connect_timeout: CONNECT_TIMEOUT, close_timeout: CLOSE_TIMEOUT, cert_store: nil)
          @options = {
            logger: logger,
            connect_timeout: connect_timeout,
            close_timeout: close_timeout,
            cert_store: cert_store
          }
        end

        # Starts a connection attempt and returns at once; the outcome reaches +listener+.
        #
        # @param url [String] the full +wss://+ or +ws://+ URL, with its query string
        # @param listener [#on_open, #on_frame, #on_ping, #on_close, #on_error]
        # @return [Connection] the attempt, which {Connection#abort} gives up on
        def connect(url, listener)
          Connection.new(url, listener, **@options).tap(&:start)
        end

        # One connection attempt and, once it opens, the connection itself.
        #
        # Its thread is the only one that reads from or closes the socket. The client's IO
        # thread writes to it, through {#send_frame} and {#close}. The websocket-driver, the
        # socket and the state are guarded by a reentrant lock, which is never held while
        # waiting for the network: the thread reads without blocking and waits outside the
        # lock, on the socket and on a pipe that {#close} and {#abort} write to.
        # Writes do block, under the lock, while the kernel's send buffer is full.
        class Connection
          READ_SIZE = 16 * 1024

          # Unwinds the thread once the client has given up on the connection.
          Abandoned = Class.new(StandardError)
          private_constant :Abandoned

          # What websocket-driver reads the URL from and writes to.
          DriverSocket = Struct.new(:url, :connection) do
            def write(data)
              connection.__send__(:write_to_socket, data)
            end
          end
          private_constant :DriverSocket

          # @api private: use {WebsocketTransport#connect}
          def initialize(url, listener, logger:, connect_timeout:, close_timeout:, cert_store:)
            @url = url
            @listener = listener
            @logger = logger
            @connect_timeout = connect_timeout
            @close_timeout = close_timeout
            @cert_store = cert_store
            @lock = Monitor.new
            @state = :connecting # then :open, :closing (the client closed it) and :closed
            @wake_reader, @wake_writer = IO.pipe
          end

          # @api private: starts the thread
          def start
            @lock.synchronize do
              @thread = Thread.new { run }
              @thread.name = THREAD_NAME
            end
            self
          rescue StandardError
            close_ios
            raise
          end

          # Sends a text frame, or a binary one when +binary+. Does nothing unless the
          # connection is open.
          #
          # @param data [String]
          # @return [void]
          def send_frame(data, binary: false)
            @lock.synchronize do
              next unless @state == :open

              binary ? @driver.binary(data) : @driver.text(data)
            end
            nil
          end

          # Closes the connection.
          #
          # An open connection sends a close frame and reports +on_close(code, reason)+ at
          # once, on the calling thread; no frame is reported after it and {#send_frame}
          # does nothing. The thread then waits up to the close timeout for the server's
          # close frame before it drops the TCP connection. An attempt that has not opened
          # yet is given up on, as {#abort} does.
          #
          # @param code [Integer] the close frame's status code
          # @param reason [String, nil]
          # @return [void]
          def close(code = 1000, reason = nil)
            @lock.synchronize do
              case @state
              when :connecting then abandon
              when :open then start_closing(code, reason)
              end
            end
            nil
          end

          # Gives up on the connection at once, without a close frame, whether or not it has
          # opened: from now on nothing reaches the listener, not even +on_close+. The thread
          # ends promptly: an attempt still resolving the host or opening the TCP connection,
          # which cannot be woken, has its thread killed.
          #
          # @return [void]
          def abort
            @lock.synchronize { abandon unless @state == :closed }
            nil
          end

          private

          def run
            tcp = nil
            uri = parse_url
            host = uri.hostname
            port = uri.port || (uri.scheme == 'wss' ? 443 : 80)
            log { "connecting to #{uri.scheme}://#{host}:#{port}" }
            tcp = Socket.tcp(host, port, connect_timeout: @connect_timeout)
            adopt(tcp)
            start_tls(host) if uri.scheme == 'wss'
            start_handshake
            read_until_closed
          rescue Abandoned
            nil
          rescue StandardError => e
            lost(e)
          ensure
            # A socket that arrived after the client gave up was never adopted.
            close_quietly(tcp) unless tcp.equal?(@tcp)
            finish
          end

          def parse_url
            uri = URI.parse(@url)
            unless %w[ws wss].include?(uri.scheme)
              raise WebSocket::Driver::URIError, "#{uri.scheme}: is not a WebSocket URL scheme"
            end

            uri
          end

          def adopt(tcp)
            @lock.synchronize do
              raise Abandoned if @state == :closed

              tcp.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1)
              @tcp = @io = tcp
            end
          end

          def start_tls(host)
            ip_address = ip_address?(host)
            ssl = OpenSSL::SSL::SSLSocket.new(@tcp, ssl_context(verify_hostname: !ip_address))
            ssl.sync_close = true
            ssl.hostname = host unless ip_address # SNI, which takes no IP address
            @lock.synchronize { @io = ssl }
            loop do
              readiness = @lock.synchronize do
                raise Abandoned if @state == :closed

                ssl.connect_nonblock(exception: false)
              end
              break unless readiness.is_a?(Symbol)

              wait_for(readiness)
            end
            ssl.post_connection_check(host)
            log { "#{ssl.ssl_version} established with #{host}" }
          end

          # Without SNI, post_connection_check alone checks the host against the certificate.
          def ssl_context(verify_hostname:)
            params = { verify_mode: OpenSSL::SSL::VERIFY_PEER, verify_hostname: verify_hostname }
            params[:cert_store] = @cert_store if @cert_store
            OpenSSL::SSL::SSLContext.new.tap { |context| context.set_params(params) }
          end

          def ip_address?(host)
            host.include?(':') || host.match?(/\A\d+(\.\d+){3}\z/)
          end

          def start_handshake
            @lock.synchronize do
              raise Abandoned if @state == :closed

              @driver = WebSocket::Driver.client(DriverSocket.new(@url, self))
              @driver.on(:open) { |_event| opened }
              @driver.on(:message) { |event| received(event.data) }
              @driver.on(:ping) { |_event| notify(:on_ping) if @state == :open }
              @driver.on(:error) { |error| @driver_error = error }
              @driver.on(:close) { |event| closed_by_driver(event.code, event.reason) }
              @driver.start
            end
          end

          def read_until_closed
            loop do
              readiness = @lock.synchronize do
                return unless reading?

                chunk = @io.read_nonblock(READ_SIZE, exception: false)
                case chunk
                when Symbol then chunk
                when nil then return ended_by_server
                else
                  @driver.parse(chunk)
                  nil
                end
              end
              wait_for(readiness) if readiness
            end
          end

          def reading?
            case @state
            when :closed then false
            when :closing
              return true if monotonic_now < @close_deadline

              log { "no close frame from the server within #{@close_timeout}s" }
              false
            else true
            end
          end

          # Waits until the socket is ready for +readiness+ (+:wait_readable+ or
          # +:wait_writable+), the pipe wakes the thread, or the close timeout runs out.
          def wait_for(readiness)
            readers = [@wake_reader]
            readers << @tcp if readiness == :wait_readable
            writers = readiness == :wait_writable ? [@tcp] : nil
            ready = IO.select(readers, writers, nil, wait_timeout)
            @wake_reader.read_nonblock(64, exception: false) if ready && ready[0].include?(@wake_reader)
          end

          def wait_timeout
            deadline = @close_deadline
            deadline && [deadline - monotonic_now, 0].max
          end

          def wake_thread
            @wake_writer.write_nonblock('.', exception: false) unless @wake_writer.closed?
          rescue IOError, SystemCallError
            nil
          end

          # Called by the websocket-driver, under the lock.
          def write_to_socket(data)
            @io.write(data)
          rescue IOError, SystemCallError, OpenSSL::SSL::SSLError => e
            lost(e)
          end

          def opened
            return unless @state == :connecting

            @state = :open
            log { 'open' }
            notify(:on_open, self)
          end

          def received(data)
            notify(:on_frame, data, data.encoding == Encoding::BINARY) if @state == :open
          end

          def closed_by_driver(code, reason)
            case @state
            when :connecting
              error = HandshakeError.new(@driver_error ? @driver_error.message : 'WebSocket handshake failed', @driver.status)
              log { "handshake failed: #{error.message}" }
              report_end(:on_error, error)
            when :open
              log { "closed by the server: #{code} #{reason}".rstrip }
              report_end(:on_close, code, reason.nil? || reason.empty? ? nil : reason)
            end
            @state = :closed
            wake_thread
          end

          def ended_by_server
            lost(EOFError.new(
              if @state == :connecting
                'Connection closed by the server before the WebSocket handshake completed'
              else
                'Connection closed by the server without a close frame'
              end
            ))
          end

          # The connection failed or dropped: reports it, unless the client is already done
          # with the connection.
          def lost(error)
            @lock.synchronize do
              case @state
              when :connecting
                log { "connection failed: #{error.class}: #{error.message}" }
                report_end(:on_error, error)
              when :open
                log { "connection lost: #{error.class}: #{error.message}" }
                report_end(:on_close, 1006, error.message)
              end
              @state = :closed
              wake_thread
            end
          end

          def start_closing(code, reason)
            log { "closing: #{code} #{reason}".rstrip }
            @state = :closing
            @close_deadline = monotonic_now + @close_timeout
            @driver.close(reason, code)
            report_end(:on_close, code, reason)
            wake_thread
          end

          def abandon
            log { 'abandoned by the client' }
            @state = :closed
            @listener = nil
            if @tcp.nil? && @thread && !@thread.equal?(Thread.current)
              # Still resolving the host or opening the TCP connection, which the pipe
              # cannot interrupt. The thread holds no lock, and at worst leaves the socket
              # Socket.tcp was opening to the garbage collector.
              @thread.kill
              close_ios
            else
              wake_thread
            end
          end

          # Runs as the thread ends, however it ends.
          def finish
            @lock.synchronize do
              lost(IOError.new('WebSocket transport stopped')) # reports nothing if already reported
              @listener = nil
              close_ios
            end
            log { 'thread finished' }
          end

          def close_ios
            [@io, @tcp, @wake_reader, @wake_writer].each { |io| close_quietly(io) }
          end

          def close_quietly(io)
            io&.close
          rescue IOError, SystemCallError, OpenSSL::SSL::SSLError
            nil
          end

          def notify(event, *args)
            deliver(@listener, event, args)
          end

          # Reports the connection's last event: nothing reaches the listener after it.
          def report_end(event, *args)
            listener = @listener
            @listener = nil
            deliver(listener, event, args)
          end

          def deliver(listener, event, args)
            listener&.public_send(event, *args)
          rescue StandardError => e
            @logger&.error { "WebsocketTransport: listener #{event} raised #{e.class}: #{e.message}" }
          end

          def log
            @logger&.debug { "WebsocketTransport: #{yield}" }
          end

          def monotonic_now
            Process.clock_gettime(Process::CLOCK_MONOTONIC)
          end
        end
      end
    end
  end
end
