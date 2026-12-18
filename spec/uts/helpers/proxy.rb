# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require 'net/http'
require 'rubygems/package'
require 'socket'
require 'stringio'
require 'zlib'

module UTS
  # The programmable proxy the proxy integration specifications put between the client
  # and the sandbox: ably/uts-proxy, described in uts/docs/proxy.md and the proxy's own
  # docs/API.md. A control API on one port opens sessions; each session listens on a port
  # of its own, forwards to the sandbox over TLS, and applies the session's rules to the
  # traffic (refusing a connection, replacing a frame, answering a request itself).
  #
  # The pinned release is downloaded once into ~/.cache/uts-proxy/<version>/, checked
  # against the release's checksums, and started on a free port the first time a test
  # asks for a session. It is stopped when the suite ends.
  #
  # - UTS_PROXY_LOCAL_PATH: a locally built proxy binary to run in place of the release.
  # - UTS_PROXY_CONTROL_URL: the control API of a proxy already running, such as
  #   +http://localhost:9100+. Nothing is downloaded or started.
  module Proxy
    VERSION = 'v0.3.0'

    # From the release's checksums.txt.
    ARCHIVE_CHECKSUMS = {
      'uts-proxy_0.3.0_darwin_amd64.tar.gz' => '1355526543c3022f87efb7f564f55200b78edc68d84c7dba2e49f63429e3b788',
      'uts-proxy_0.3.0_darwin_arm64.tar.gz' => 'a948f99b7daf9b3bffff742f6405637d40a79947389309eed5f87e59026de9a5',
      'uts-proxy_0.3.0_linux_amd64.tar.gz' => 'de741ba21f3630fea4f59714d00585638d565005599ecd84179931eba248f280',
      'uts-proxy_0.3.0_linux_arm64.tar.gz' => '15b5ca87c40c2c4ff350c94af1911cea0ad6be5a2d890ba41029bc4b8bc52c61'
    }.freeze

    RELEASE_URL = "https://github.com/ably/uts-proxy/releases/download/#{VERSION}"
    CACHE_DIR = File.join(ENV.fetch('XDG_CACHE_HOME', File.join(Dir.home, '.cache')), 'uts-proxy', VERSION)

    # The session's idle timeout, the specifications' +timeoutMs+. The proxy's default,
    # 30 s from the last traffic, is shorter than a test that delays a response by 20 s
    # and then reads the log.
    SESSION_TIMEOUT_MS = 120_000

    # Seconds a started proxy has to answer GET /health, and a control call to answer.
    STARTUP_TIMEOUT = 15
    CONTROL_TIMEOUT = 15

    # How long one proxy example may run, in seconds. The specifications allow up to 30 s
    # for a single reconnection over the real network.
    EXAMPLE_TIMEOUT = 120

    # Seconds {Session#close} waits for the control API.
    CLOSE_TIMEOUT = 2

    # Raised when the control API refuses a call or can't be reached.
    class Error < StandardError; end
    # The control API answered 404: no such session.
    class NotFound < Error; end
    # The control API didn't answer in time.
    class TimedOut < Error; end

    # One session: the specifications' +ProxySession+.
    class Session
      attr_reader :session_id, :proxy_port

      def initialize(session_id, proxy_port)
        @session_id = session_id
        @proxy_port = proxy_port
        @closed = false
      end

      # Always "localhost".
      def proxy_host
        'localhost'
      end

      # +position+ is 'append' or 'prepend'. Rules are evaluated in order and the first
      # match wins.
      def add_rules(rules, position: 'append')
        Proxy.request(:post, "#{path}/rules", { 'rules' => rules, 'position' => position })
      end

      # An imperative action on the session's open WebSocket, such as
      # +{ type: 'disconnect' }+. The control API answers 409 when none is open.
      def trigger_action(action)
        Proxy.request(:post, "#{path}/actions", action)
      end

      # Every event the proxy recorded, in order, as the Hashes the control API sends:
      # string keys with the names in docs/API.md (+'type'+, +'queryParams'+...).
      def log
        Proxy.request(:get, "#{path}/log").fetch('events', nil) || []
      end
      alias get_log log

      # Tears the session down and frees its port. Never raises: a session the proxy
      # already expired is nothing to fail a test over. The proxy holds the DELETE until
      # any request a rule is delaying has finished, but has stopped serving the session
      # by then, so the call doesn't wait for it.
      def close
        return if @closed

        @closed = true
        Proxy.request(:delete, path, read_timeout: CLOSE_TIMEOUT)
      rescue NotFound, TimedOut
        nil
      rescue Error => e
        warn "Could not close proxy session #{session_id}: #{e.message}"
      end

      private

      def path
        "/sessions/#{session_id}"
      end
    end

    class << self
      # The specifications' +create_proxy_session+. +rules+ are the rule objects a
      # specification writes out, as Hashes, passed to the control API unchanged.
      def create_session(endpoint:, rules: [], port: nil, timeout_ms: SESSION_TIMEOUT_MS)
        host = Ably::Internal.primary_domain(endpoint)
        body = { 'target' => { 'realtimeHost' => host, 'restHost' => host }, 'rules' => rules }
        body['port'] = port if port
        body['timeoutMs'] = timeout_ms if timeout_ms
        created = request(:post, '/sessions', body)
        Session.new(created.fetch('sessionId'), created.fetch('proxy').fetch('port'))
      end

      # Calls the control API, once, and returns its parsed JSON answer.
      def request(method, path, body = nil, read_timeout: CONTROL_TIMEOUT)
        uri = URI("#{control_url}#{path}")
        request = Net::HTTP.const_get(method.to_s.capitalize).new(uri)
        if body
          request['Content-Type'] = 'application/json'
          request.body = JSON.generate(body)
        end
        response = Net::HTTP.start(uri.host, uri.port, open_timeout: CONTROL_TIMEOUT, read_timeout: read_timeout,
                                                       max_retries: 0) do |http|
          http.request(request)
        end
        unless response.is_a?(Net::HTTPSuccess)
          error = response.is_a?(Net::HTTPNotFound) ? NotFound : Error
          raise error, "#{method.to_s.upcase} #{path} answered #{response.code}: #{response.body}"
        end

        response.body.to_s.empty? ? {} : JSON.parse(response.body)
      rescue Net::OpenTimeout, Net::ReadTimeout => e
        raise TimedOut, "#{method.to_s.upcase} #{path} timed out: #{e.message}"
      rescue SystemCallError => e
        raise Error, "#{method.to_s.upcase} #{path} failed: #{e.class}: #{e.message}"
      end

      # The control API's base URL, starting the proxy on first use.
      def control_url
        (@mutex ||= Mutex.new).synchronize { @control_url ||= ENV['UTS_PROXY_CONTROL_URL']&.chomp('/') || start }
      end

      # Stops the proxy this run started, if it started one.
      def stop
        pid = @pid
        @pid = nil
        @control_url = nil
        return unless pid

        Process.kill('TERM', pid)
        deadline = monotonic_now + 5
        sleep 0.05 while Process.waitpid(pid, Process::WNOHANG).nil? && monotonic_now < deadline
        Process.kill('KILL', pid) if Process.waitpid(pid, Process::WNOHANG).nil?
      rescue Errno::ESRCH, Errno::ECHILD
        nil
      ensure
        File.delete(@output) if @output && File.exist?(@output)
      end

      private

      def start
        port = free_port
        FileUtils.mkdir_p(CACHE_DIR)
        @output = File.join(CACHE_DIR, "uts-proxy-#{Process.pid}.log")
        @pid = Process.spawn(binary, '--port', port.to_s, in: File::NULL, out: @output, err: %i[child out])
        at_exit { stop }
        url = "http://localhost:#{port}"
        wait_for_health(url)
        url
      end

      def wait_for_health(url)
        deadline = monotonic_now + STARTUP_TIMEOUT
        loop do
          return if healthy?(url)

          if Process.waitpid(@pid, Process::WNOHANG)
            raise Error, "uts-proxy exited before it was healthy:\n#{File.read(@output)}"
          end
          raise Error, "uts-proxy didn't answer GET /health within #{STARTUP_TIMEOUT}s" if monotonic_now > deadline

          sleep 0.1
        end
      end

      def healthy?(url)
        uri = URI("#{url}/health")
        Net::HTTP.start(uri.host, uri.port, open_timeout: 1, read_timeout: 1) { |http| http.get(uri.path).is_a?(Net::HTTPSuccess) }
      rescue SystemCallError, Net::OpenTimeout, Net::ReadTimeout
        false
      end

      # The proxy binary: UTS_PROXY_LOCAL_PATH, or the pinned release from the cache,
      # downloaded the first time. A file lock stops two runs downloading at once.
      def binary
        return ENV['UTS_PROXY_LOCAL_PATH'] if ENV['UTS_PROXY_LOCAL_PATH']

        path = File.join(CACHE_DIR, 'uts-proxy')
        FileUtils.mkdir_p(CACHE_DIR)
        File.open(File.join(CACHE_DIR, 'download.lock'), File::RDWR | File::CREAT) do |lock|
          lock.flock(File::LOCK_EX)
          download(path) unless File.executable?(path)
        end
        path
      end

      def download(path)
        archive = archive_name
        data = fetch("#{RELEASE_URL}/#{archive}")
        actual = Digest::SHA256.hexdigest(data)
        expected = ARCHIVE_CHECKSUMS.fetch(archive)
        raise Error, "#{archive} has sha256 #{actual}, expected #{expected}" unless actual == expected

        binary = extract(data, 'uts-proxy') or raise Error, "#{archive} holds no uts-proxy binary"
        partial = "#{path}.#{Process.pid}.tmp"
        File.binwrite(partial, binary)
        File.chmod(0o755, partial)
        File.rename(partial, path)
      end

      def archive_name
        os = RbConfig::CONFIG['host_os'] =~ /darwin/ ? 'darwin' : 'linux'
        arch = RbConfig::CONFIG['host_cpu'] =~ /arm64|aarch64/ ? 'arm64' : 'amd64'
        "uts-proxy_#{VERSION.delete_prefix('v')}_#{os}_#{arch}.tar.gz"
      end

      # GitHub answers a release download with a redirect to its object store.
      def fetch(url, redirects = 5)
        uri = URI(url)
        response = Net::HTTP.get_response(uri)
        case response
        when Net::HTTPSuccess then response.body
        when Net::HTTPRedirection
          raise Error, "Too many redirects fetching #{url}" if redirects.zero?

          fetch(URI.join(url, response['location']).to_s, redirects - 1)
        else
          raise Error, "GET #{url} answered #{response.code}"
        end
      end

      def extract(archive, name)
        Gem::Package::TarReader.new(Zlib::GzipReader.new(StringIO.new(archive))) do |tar|
          tar.each { |entry| return entry.read if entry.file? && File.basename(entry.full_name) == name }
        end
        nil
      end

      def free_port
        server = TCPServer.new('127.0.0.1', 0)
        server.addr[1]
      ensure
        server&.close
      end

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end

    def self.configure(config)
      # The realtime tier's own timeout covers spec/uts/realtime (see UTS::Realtime).
      config.around(:example, file_path: %r{spec/uts/rest/.*/proxy/}) do |example|
        Timeout.timeout(EXAMPLE_TIMEOUT, Realtime::ExampleTimeout, "example ran past #{EXAMPLE_TIMEOUT}s") { example.run }
      end

      config.after(:example, file_path: %r{spec/uts/.*/proxy/}) do
        # Clients first, so none is left talking to a session that's gone.
        uts_realtime_teardown
        uts_proxy_sessions.each(&:close)
      end

      config.after(:suite) { Proxy.stop }
    end
  end

  module Helpers
    # The specifications' +create_proxy_session(endpoint: "nonprod:sandbox", rules: [...])+.
    # The session is closed when the test ends.
    def create_proxy_session(endpoint: Sandbox.endpoint, rules: [], port: nil, timeout_ms: Proxy::SESSION_TIMEOUT_MS)
      session = Proxy.create_session(endpoint: endpoint, rules: rules, port: port, timeout_ms: timeout_ms)
      uts_proxy_sessions << session
      session
    end

    # The client options every proxy specification gives: +endpoint: "localhost"+ (which
    # also disables the fallback hosts, REC2c2), the session's port, no TLS, JSON so the
    # proxy can read the frames, and no automatic connection.
    def proxy_client_options(session)
      { endpoint: session.proxy_host, port: session.proxy_port, tls: false, use_binary_protocol: false,
        auto_connect: false }
    end

    # A realtime client through +session+. Options are added to {#proxy_client_options}.
    def proxy_realtime_client(session, **options)
      sandbox_realtime_client(**proxy_client_options(session), **options)
    end

    # A REST client through +session+. Options are added to {#proxy_client_options}.
    def proxy_rest_client(session, **options)
      sandbox_rest_client(**proxy_client_options(session).reject { |name, _| name == :auto_connect }, **options)
    end

    # The specifications' JWT +authCallback+: signs an Ably JWT with +key+ (the sandbox's
    # full-access key by default) and makes no request, so nothing reaches the proxy. A
    # client on the proxy can't use the key itself: the proxy speaks plain HTTP to the
    # client, and RSC18 refuses Basic Auth without TLS. The JWT carries the server
    # client-type claim (see {UTS::SDK_CLIENT_TYPE}). Each call is appended to +calls+.
    def jwt_auth_callback(key = sandbox.key(0), client_id: nil, calls: nil)
      lambda do |token_params|
        calls&.<<(token_params)
        generate_jwt(key_name: key.key_name, key_secret: key.key_secret, client_id: client_id,
                     client_type: SDK_CLIENT_TYPE)
      end
    end

    # @api private
    def uts_proxy_sessions
      @uts_proxy_sessions ||= []
    end
  end
end
