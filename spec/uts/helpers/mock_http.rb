# frozen_string_literal: true

require 'faraday'
require 'json'
require 'msgpack'
require 'uri'

module UTS
  # The mock HTTP client of uts/rest/unit/helpers/mock_http.md.
  #
  # A client reaches it through the +:http_adapter+ client option, which installs
  # {MockHttpClient::Adapter} as the Faraday adapter of that one client, so nothing is
  # global and no request leaves the process. Every request the client makes first raises
  # a {PendingConnection}, then, if the connection succeeds, a {PendingRequest}.
  #
  # Each is offered to the handler the test gave (+on_connection_attempt+ or
  # +on_request+). Without a handler, or when the handler does not respond, it waits to
  # be collected by {#await_connection_attempt} or {#await_request}, which is the
  # specification's await pattern; the request blocks the thread that made it until the
  # test responds, so the test must make that request from another thread (see
  # {UTS::Helpers#in_background}).
  class MockHttpClient
    # How long a request waits for the test to respond before failing, in seconds. It is
    # a guard against a test that never responds, not a delay any test relies on.
    RESPONSE_TIMEOUT = 5

    # The library raises these where a real adapter would, so its handling of each is
    # exercised as it stands.
    class ConnectionRefused < Faraday::ConnectionFailed; end
    class DnsError < Faraday::ConnectionFailed; end

    attr_accessor :on_connection_attempt, :on_request
    attr_reader :connection_attempts, :captured_requests

    def initialize(on_connection_attempt: nil, on_request: nil)
      @on_connection_attempt = on_connection_attempt
      @on_request = on_request
      @mutex = Mutex.new
      @condition = ConditionVariable.new
      reset
    end

    # The value to pass as a client's +:http_adapter+ option.
    def adapter
      [Adapter, self]
    end

    # Waits for a connection attempt the handler left unanswered and returns it.
    def await_connection_attempt(timeout: RESPONSE_TIMEOUT)
      take(@unanswered_connections, 'connection attempt', timeout)
    end

    # Waits for a request the handler left unanswered and returns it.
    def await_request(timeout: RESPONSE_TIMEOUT)
      take(@unanswered_requests, 'request', timeout)
    end

    def reset
      @mutex.synchronize do
        @connection_attempts = []
        @captured_requests = []
        @unanswered_connections = []
        @unanswered_requests = []
      end
    end

    # @api private: called by {Adapter} on the thread making the request.
    def perform(env)
      connection = PendingConnection.new(env)
      record(connection, @connection_attempts, @unanswered_connections, on_connection_attempt)
      connection.outcome.raise_failure(env)

      request = PendingRequest.new(env)
      record(request, @captured_requests, @unanswered_requests, on_request)
      request.outcome
    end

    private

    def record(pending, log, unanswered, handler)
      @mutex.synchronize { log << pending }
      handler&.call(pending)
      return if pending.answered?

      @mutex.synchronize do
        unanswered << pending
        @condition.broadcast
      end
    end

    def take(unanswered, what, timeout)
      deadline = monotonic_now + timeout
      @mutex.synchronize do
        while unanswered.empty?
          remaining = deadline - monotonic_now
          raise "MockHttpClient: no #{what} arrived within #{timeout}s" if remaining <= 0

          @condition.wait(@mutex, remaining)
        end
        unanswered.shift
      end
    end

    def monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    # Something a test answers once: a connection attempt or a request. The thread that
    # raised it blocks in {#outcome} until it is answered.
    class Pending
      attr_reader :timestamp

      def initialize
        @timestamp = Time.now
        @mutex = Mutex.new
        @condition = ConditionVariable.new
        @answered = false
      end

      def answered?
        @mutex.synchronize { @answered }
      end

      def outcome
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + RESPONSE_TIMEOUT
        @mutex.synchronize do
          until @answered
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            raise "MockHttpClient: #{description} was never answered" if remaining <= 0

            @condition.wait(@mutex, remaining)
          end
          @outcome
        end
      end

      private

      def answer(value)
        @mutex.synchronize do
          raise "MockHttpClient: #{description} has already been answered" if @answered

          @answered = true
          @outcome = value
          @condition.broadcast
        end
      end
    end

    class PendingConnection < Pending
      attr_reader :host, :port, :tls

      def initialize(env)
        super()
        @host = env.url.host
        @port = env.url.port
        @tls = env.url.scheme == 'https'
      end

      def respond_with_success
        answer(ConnectionOutcome.new(nil))
      end

      def respond_with_refused
        answer(ConnectionOutcome.new(ConnectionRefused.new("Connection refused - connect(2) for #{host}:#{port}")))
      end

      def respond_with_timeout
        answer(ConnectionOutcome.new(Faraday::TimeoutError.new("Connection timed out connecting to #{host}:#{port}")))
      end

      def respond_with_dns_error
        answer(ConnectionOutcome.new(DnsError.new("Could not resolve host: #{host}")))
      end

      private

      def description
        "#{host}:#{port}"
      end
    end

    ConnectionOutcome = Struct.new(:failure) do
      def raise_failure(_env)
        raise failure if failure
      end
    end

    # The URL a request was made to.
    class RecordedUrl
      attr_reader :scheme, :host, :port, :path, :query_params

      def initialize(uri)
        @uri = uri
        @scheme = uri.scheme
        @host = uri.host
        @port = uri.port
        @path = uri.path
        @query_params = URI.decode_www_form(uri.query.to_s).to_h
      end

      def to_s
        @uri.to_s
      end
    end

    # A case-insensitive view of the headers a request carried.
    class RecordedHeaders
      include Enumerable

      def initialize(headers)
        @headers = headers.to_h.each_with_object({}) { |(name, value), hash| hash[name.to_s.downcase] = [name.to_s, value] }
      end

      def [](name)
        @headers[name.to_s.downcase]&.last
      end

      def key?(name)
        @headers.key?(name.to_s.downcase)
      end
      alias include? key?
      alias has_key? key?

      def each(&block)
        to_h.each(&block)
      end

      def to_h
        @headers.values.to_h
      end

      def inspect
        to_h.inspect
      end
    end

    class PendingRequest < Pending
      attr_reader :url, :method, :headers, :body

      def initialize(env)
        super()
        @url = RecordedUrl.new(env.url)
        @method = env.method.to_s.upcase
        @headers = RecordedHeaders.new(env.request_headers)
        @body = env.body.to_s.dup.force_encoding(Encoding::BINARY)
        @request_timeout = env.request.timeout
        @accept = @headers['Accept'].to_s
      end

      def path
        url.path
      end

      # Responds with +status+ and +body+. A Hash or Array body is encoded the way the
      # request asked for in its Accept header (or as the Content-Type given in +headers+
      # says), so a spec exercising the binary protocol needs nothing special. A String
      # body goes out as it stands.
      def respond_with(status, body = nil, headers = {})
        answer(ResponseOutcome.new(status, *encode(body, headers)))
      end

      # Responds after +delay_ms+ milliseconds. A delay the client's request timeout would
      # expire before is not waited out: the request times out at once, as it would have.
      def respond_with_delay(delay_ms, status, body = nil, headers = {})
        if @request_timeout && delay_ms / 1000.0 >= @request_timeout
          respond_with_timeout
        else
          answer(ResponseOutcome.new(status, *encode(body, headers), delay_ms / 1000.0))
        end
      end

      def respond_with_timeout
        answer(Faraday::TimeoutError.new("Request to #{url} timed out"))
      end

      private

      def description
        "#{method} #{url}"
      end

      def encode(body, headers)
        headers = headers.transform_keys(&:to_s)
        content_type_name = headers.keys.find { |name| name.casecmp?('Content-Type') }
        content_type = content_type_name && headers[content_type_name]

        case body
        when Hash, Array
          content_type ||= @accept.include?('msgpack') ? 'application/x-msgpack' : 'application/json'
          encoded = content_type.include?('msgpack') ? MessagePack.pack(body) : JSON.generate(body)
        when nil
          encoded = ''
        else
          content_type ||= 'text/plain'
          encoded = body.to_s
        end

        headers = headers.reject { |name, _| name.casecmp?('Content-Type') }
        headers['Content-Type'] = content_type if content_type
        [encoded, headers]
      end
    end

    ResponseOutcome = Struct.new(:status, :body, :headers, :delay)

    # The Faraday adapter that hands each request to a {MockHttpClient}.
    class Adapter < Faraday::Adapter
      def initialize(app, mock_http, options = {})
        super(app, options)
        @mock_http = mock_http
      end

      def call(env)
        super
        outcome = @mock_http.perform(env)
        raise outcome if outcome.kind_of?(Exception)

        sleep outcome.delay if outcome.delay
        save_response(env, outcome.status, outcome.body, outcome.headers)
        @app.call(env)
      end
    end
  end
end
