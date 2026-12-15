require 'faraday'
require 'json'
require 'logger'
require 'uri'

require 'typhoeus'
require 'faraday/typhoeus'

require 'ably/pubsub/http/middleware/exceptions'

module Ably
  module PubSub
    module Http
      # A client that offers a simple stateless API to interact directly with Ably's REST API.
      #
      class Client
        include Ably::Modules::Conversions
        include Ably::Modules::HttpHelpers
        extend Forwardable
        using Ably::Util::AblyExtensions

        MAX_MESSAGE_SIZE = 65536 # See spec TO3l8
        MAX_FRAME_SIZE = 524288 # See spec TO3l8

        # Configuration for HTTP timeouts and HTTP request reattempts to fallback hosts
        HTTP_DEFAULTS = {
          open_timeout:       4,
          request_timeout:    10,
          max_retry_duration: 15,
          max_retry_count:    3
        }.freeze

        FALLBACK_RETRY_TIMEOUT = 10 * 60

        # Faraday 1.0 introduced new error types, however we want to support Faraday <1 too which only used Faraday::ClientError
        FARADAY_CLIENT_OR_SERVER_ERRORS = if defined?(Faraday::ParsingError)
          [Faraday::ClientError, Faraday::ServerError, Faraday::ConnectionFailed, Faraday::SSLError, Faraday::ParsingError]
        else
          Faraday::ClientError
        end

        def_delegators :auth, :client_id, :auth_options

        # The +:endpoint+ client option: a routing policy name such as +main+, a +nonprod:[id]+ routing policy, or a hostname
        # @spec REC1
        # @return [String]
        attr_reader :endpoint

        # The domain that REST requests and realtime connections are sent to, derived from {#endpoint}
        # @spec REC1b
        # @return [String]
        attr_reader :primary_domain

        # The protocol configured for this client, either binary `:msgpack` or text based `:json`
        # @return [Symbol]
        attr_reader :protocol

        # Client agent i.e. `example-gem/1.2.0 ably-pubsub-ruby/1.1.5 ruby/3.1.1`
        # @return [String]
        attr_reader :agent

        # An {Ably::Auth} object.
        # @spec RSC5
        # @return [Ably::Auth]
        attr_reader :auth

        # A {Ably::PubSub::Http::Channels} object.
        # @spec RSN1
        # @return [Ably::PubSub::Http::Channels]
        attr_reader :channels

        # Log level configured for this {Client}
        # @return [Logger::Severity]
        attr_reader :log_level

        # The custom port for non-TLS requests if it was provided with the option +:port+ when the {Client} was created
        # @return [Integer,Nil]
        attr_reader :custom_port

        # The custom TLS port for TLS requests if it was provided with the option +:tls_port+ when the {Client} was created
        # @return [Integer,Nil]
        attr_reader :custom_tls_port

        # The immutable configured HTTP defaults for this client.
        # See {#initialize} for the configurable HTTP defaults prefixed with +http_+
        # @return [Hash]
        attr_reader :http_defaults

        # The registered encoders that are used to encode and decode message payloads
        # @return [Array<Ably::Models::MessageEncoder::Base>]
        # @api private
        attr_reader :encoders

        # The additional options passed to this Client's #initialize method not available as attributes of this class
        # @return [Hash]
        # @api private
        attr_reader :options

        # The list of fallback hosts to be used by this client
        # if empty or nil then fallback host functionality is disabled
        attr_reader :fallback_hosts

        # Whether the {Client} has to add a random identifier to the path of a request
        # @return [Boolean]
        attr_reader :add_request_ids

        # Retries are logged by default to warn and error. When true, retries are logged at info level
        # @return [Boolean]
        # @api private
        attr_reader :log_retries_as_info

        # True when idempotent publishing is enabled for all messages published via REST.
        # When this feature is enabled, the client library will add a unique ID to every published message (without an ID)
        # ensuring any failed published attempts (due to failures such as HTTP requests failing mid-flight) that are
        # automatically retried will not result in duplicate messages being published to the Ably platform.
        # Note: This is a beta unsupported feature!
        # @return [Boolean]
        attr_reader :idempotent_rest_publishing

        # Max message size (TO2, TO3l8) by default (65536 bytes) 64KiB
        # @return [Integer]
        attr_reader :max_message_size

        # Max frame size (TO2, TO3l8) by default (524288 bytes) 512KiB
        # @return [Integer]
        attr_reader :max_frame_size

        # The Faraday adapter given in the +:http_adapter+ option, as the arguments to
        # +Faraday::RackBuilder#adapter+, or nil when none was given. Tests use it to serve
        # every HTTP request the client makes, authUrl requests included, from a mock.
        # @return [Array, nil]
        # @api private
        attr_reader :custom_http_adapter

        # Refuses direct construction: the package a client is created from is what declares
        # the client's side to the platform, and a directly constructed client declares none.
        # Use {Ably::PubSub::Server.create_http_client} from the +ably-pubsub-server+ gem.
        #
        # @raise [Ably::Exceptions::DirectConstructionNotSupported] always
        def self.new(*args, **kwargs, &block)
          raise Ably::Internal.direct_construction_error(
            'Ably::PubSub::Http::Client.new', 'Ably::PubSub::Server.create_http_client(options)'
          )
        end

        # Constructs a {Ably::PubSub::Http::Client} object using an Ably API key or token string.
        #
        # @spec RSC1
        #
        # @param [Hash,String] options an options Hash or String used to configure the client and the authentication, or String with an API key or Token ID
        # @option options [Boolean]                 :tls                 (true) When false, TLS is disabled. Please note Basic Auth is disallowed without TLS as secrets cannot be transmitted over unsecured connections.
        # @option options [String]                  :key                 API key comprising the key name and key secret in a single string
        # @option options [String]                  :token               Token string or {Models::TokenDetails} used to authenticate requests
        # @option options [String]                  :token_details       {Models::TokenDetails} used to authenticate requests
        # @option options [Boolean]                 :use_token_auth      Will force Basic Auth if set to false, and Token auth if set to true
        # @option options [String]                  :endpoint            ('main') A routing policy name such as 'main', a non-production routing policy such as 'nonprod:sandbox', or a hostname such as 'localhost'
        # @option options [Symbol]                  :protocol            (:msgpack) Protocol used to communicate with Ably, :json and :msgpack currently supported
        # @option options [Boolean]                 :use_binary_protocol (true) When true will use the MessagePack binary protocol, when false it will use JSON encoding. This option will overide :protocol option
        # @option options [Logger::Severity,Symbol] :log_level           (Logger::WARN) Log level for the standard Logger that outputs to STDOUT. Can be set to :fatal (Logger::FATAL), :error (Logger::ERROR), :warn (Logger::WARN), :info (Logger::INFO), :debug (Logger::DEBUG) or :none
        # @option options [Logger]                  :logger              A custom logger can be used however it must adhere to the Ruby Logger interface, see http://www.ruby-doc.org/stdlib-3.1.1/libdoc/logger/rdoc/Logger.html
        # @option options [String]                  :client_id           client ID identifying this connection to other clients
        # @option options [String]                  :auth_url            a URL to be used to GET or POST a set of token request params, to obtain a signed token request
        # @option options [Hash]                    :auth_headers        a set of application-specific headers to be added to any request made to the +auth_url+
        # @option options [Hash]                    :auth_params         a set of application-specific query params to be added to any request made to the +auth_url+
        # @option options [Symbol]                  :auth_method         (:get) HTTP method to use with +auth_url+, must be either +:get+ or +:post+
        # @option options [Proc]                    :auth_callback       when provided, the Proc will be called with the token params hash as the first argument, whenever a new token is required.
        #                                                                The Proc should return a token string, {Ably::Models::TokenDetails} or JSON equivalent, {Ably::Models::TokenRequest} or JSON equivalent
        # @option options [Boolean]                 :query_time          when true will query the {https://www.ably.com Ably} system for the current time instead of using the local time
        # @option options [Hash]                    :default_token_params   convenience to pass in +token_params+ that will be used as a default for all token requests. See {Auth#create_token_request}
        #
        # @option options [Integer]                 :http_open_timeout       (4 seconds) timeout in seconds for opening an HTTP connection for all HTTP requests
        # @option options [Integer]                 :http_request_timeout    (10 seconds) timeout in seconds for any single complete HTTP request and response
        # @option options [Integer]                 :http_max_retry_count    (3) maximum number of fallback host retries for HTTP requests that fail due to network issues or server problems
        # @option options [Integer]                 :http_max_retry_duration (15 seconds) maximum elapsed time in which fallback host retries for HTTP requests will be attempted i.e. if the first default host attempt takes 5s, and then the subsequent fallback retry attempt takes 7s, no further fallback host attempts will be made as the total elapsed time of 12s exceeds the default 10s limit
        #
        # @option options [Array<String>]           :fallback_hosts              When an array of fallback hosts are provided, these fallback hosts are always used if a request fails to the primary domain. If an empty array is provided, the fallback host functionality is disabled.
        #                                                                         When not provided, fallback hosts are derived from +:endpoint+, and none are used if +:endpoint+ is a hostname
        # @option options [Integer]                 :fallback_retry_timeout     (600 seconds) amount of time in seconds a REST client will continue to use a working fallback host when the primary fallback host has previously failed
        #
        # @option options [Boolean]                 :add_request_ids             (false) When true, adds a unique request_id to each request sent to Ably servers. This is handy when reporting issues, because you can refer to a specific request.
        # @option options [Boolean]                 :idempotent_rest_publishing  (false if ver < 1.2) When true, idempotent publishing is enabled for all messages published via REST
        # @option options [Integer]                 :max_message_size            (65536 bytes) Maximum size of all messages when publishing via REST publish()
        # @option options [Integer]                 :max_frame_size              (524288 bytes) Maximum size of frame
        #
        # @return [Ably::PubSub::Http::Client]
        #
        # @example
        #    # Create a new client authenticating with basic auth using a String object
        #    client = Ably::PubSub::Server.create_http_client('key.id:secret')
        #
        #    # Construct a client using a Hash object.
        #    client = Ably::PubSub::Server.create_http_client(key: 'key.id:secret', client_id: 'john')
        #
        # Applications do not call this constructor: {.new} refuses direct construction, and
        # a per-side package reaches it through {Ably::Internal.create_http_client}.
        #
        def initialize(options)
          raise ArgumentError, 'Options Hash is expected' if options.nil?

          options = options.clone
          if options.kind_of?(String)
            options = if options.match(Auth::API_KEY_REGEX)
              { key: options }
            else
              { token: options }
            end
          end

          @agent               = options.delete(:agent) || Ably::AGENT
          # Additive agent entries (`identifier => version`), appended to the base agent
          # string. This is how a package layered on this one (such as ably-pubsub-server)
          # declares itself — including the side-declaring entry that MAU classification
          # reads — without replacing the base identifiers the way :agent does.
          options.delete(:agents).to_h.each do |identifier, version|
            @agent = "#{@agent} #{version ? "#{identifier}/#{version}" : identifier}"
          end
          @realtime_client     = options.delete(:realtime_client)
          @custom_http_adapter = options.delete(:http_adapter)

          @endpoint            = (options.delete(:endpoint) || Ably::ENDPOINT).to_s
          @primary_domain      = Ably::Internal.primary_domain(endpoint)
          @tls                 = options.delete_with_default(:tls, true)
          @protocol            = options.delete(:protocol) || :msgpack
          @debug_http          = options.delete(:debug_http)
          @log_level           = options.delete(:log_level) || ::Logger::WARN
          @custom_logger       = options.delete(:logger)
          @custom_port         = options.delete(:port)
          @custom_tls_port     = options.delete(:tls_port)
          @add_request_ids     = options.delete(:add_request_ids)
          @log_retries_as_info = options.delete(:log_retries_as_info)
          @max_message_size    = options.delete(:max_message_size) || MAX_MESSAGE_SIZE
          @max_frame_size      = options.delete(:max_frame_size) || MAX_FRAME_SIZE
          @idempotent_rest_publishing = options.delete_with_default(:idempotent_rest_publishing, true)

          # REC2a2, REC2c
          @fallback_hosts = options.delete(:fallback_hosts) || Ably::Internal.fallback_domains(endpoint)

          options[:fallback_retry_timeout] ||= FALLBACK_RETRY_TIMEOUT

          # Take option keys prefixed with `http_`, remove the http_ and
          # check if the option exists in HTTP_DEFAULTS.  If so, update http_defaults
          @http_defaults = HTTP_DEFAULTS.dup
          options.each do |key, val|
            if http_key = key[/^http_(.+)/, 1]
              # Typhoeus converts decimal durations to milliseconds, so 0.0001 timeout is treated as 0 (no timeout)
              val = 0.001 if val.kind_of?(Numeric) && (val > 0) && (val < 0.001)
              @http_defaults[http_key.to_sym] = val if val && @http_defaults.has_key?(http_key.to_sym)
            end
          end
          @http_defaults.freeze

          if @log_level == :none
            @custom_logger = Ably::Models::NilLogger.new
          else
            @log_level = ::Logger.const_get(log_level.to_s.upcase) if log_level.kind_of?(Symbol) || log_level.kind_of?(String)
          end

          options.delete(:use_binary_protocol).tap do |use_binary_protocol|
            if use_binary_protocol == true
              @protocol = :msgpack
            elsif use_binary_protocol == false
              @protocol = :json
            end
          end
          raise ArgumentError, 'Protocol is invalid.  Must be either :msgpack or :json' unless [:msgpack, :json].include?(@protocol)

          token_params = options.delete(:default_token_params) || {}
          @options = options
          init_auth_options = options.select do |key, _|
            Auth::AUTH_OPTIONS_KEYS.include?(key.to_s)
          end

          @auth     = Auth.new(self, token_params, init_auth_options)
          @channels = Ably::PubSub::Http::Channels.new(self)
          @encoders = []

          options.freeze

          initialize_default_encoders
        end

        # Return a REST {Ably::PubSub::Http::Channel} for the given name
        #
        # @param (see Ably::PubSub::Http::Channels#get)
        #
        # @return (see Ably::PubSub::Http::Channels#get)
        def channel(name, channel_options = {})
          channels.get(name, channel_options)
        end

        # Queries the REST /stats API and retrieves your application's usage statistics. Returns a {Ably::Models::PaginatedResult} object, containing an array of {Ably::Models::Stats} objects. See the Stats docs.
        #
        # @spec RSC6a, RSC6b1, RSC6b2, RSC6b3, RSC6b4
        #
        # @param [Hash] options the options for the stats request
        # @option options [Integer,Time] :start      The time from which stats are retrieved, specified as milliseconds since the Unix epoch. RSC6b1
        # @option options [Integer,Time] :end        The time until stats are retrieved, specified as milliseconds since the Unix epoch. RSC6b1
        # @option options [Symbol]       :direction  The order for which stats are returned in. Valid values are backwards which orders stats from most recent to oldest, or forwards which orders stats from oldest to most recent. The default is backwards. RSC6b2
        # @option options [Integer]      :limit      An upper limit on the number of stats returned. The default is 100, and the maximum is 1000. RSC6b3
        # @option options [Symbol]       :unit       minute, hour, day or month. Based on the unit selected, the given start or end times are rounded down to the start of the relevant interval depending on the unit granularity of the query. RSC6b4
        #
        # @return [Ably::Models::PaginatedResult<Ably::Models::Stats>] A {Ably::Models::PaginatedResult} object containing an array of {Ably::Models::Stats} objects.
        #
        def stats(options = {})
          options = {
            :direction => :backwards,
            :unit      => :minute,
            :limit     => 100
          }.merge(options)

          [:start, :end].each { |option| options[option] = as_since_epoch(options[option]) if options.has_key?(option) }
          raise ArgumentError, ":end must be equal to or after :start" if options[:start] && options[:end] && (options[:start] > options[:end])

          paginated_options = {
            coerce_into: 'Ably::Models::Stats'
          }

          url = '/stats'
          response = get(url, options)

          Ably::Models::PaginatedResult.new(response, url, self, paginated_options)
        end

        # Retrieves the time from the Ably service as milliseconds since the Unix epoch. Clients that do not have access
        # to a sufficiently well maintained time source and wish to issue Ably {Ably::Models::TokenRequest} with
        # a more accurate timestamp should use the {Ably::PubSub::Http::Client#queryTime} property instead of this method.
        #
        # @spec RSC16
        #
        # @return [Time] The time as milliseconds since the Unix epoch.
        def time
          response = get('/time', {}, send_auth_header: false)

          as_time_from_epoch(response.body.first)
        end

        # @!attribute [r] use_tls?
        # @return [Boolean] True if client is configured to use TLS for all Ably communication
        def use_tls?
          @tls == true
        end

        # Perform an HTTP GET request to the API using configured authentication
        #
        # @return [Faraday::Response]
        #
        # @api private
        def get(path, params = {}, options = {})
          raw_request(:get, path, params, options)
        end

        # Perform an HTTP POST request to the API using configured authentication
        #
        # @return [Faraday::Response]
        #
        # @api private
        def post(path, params, options = {})
          raw_request(:post, path, params, options)
        end

        # Perform an HTTP PUT request to the API using configured authentication
        #
        # @return [Faraday::Response]
        #
        # @api private
        def put(path, params, options = {})
          raw_request(:put, path, params, options)
        end

        # Perform an HTTP PATCH request to the API using configured authentication
        #
        # @return [Faraday::Response]
        #
        # @api private
        def patch(path, params, options = {})
          raw_request(:patch, path, params, options)
        end

        # Perform an HTTP DELETE request to the API using configured authentication
        #
        # @return [Faraday::Response]
        #
        # @api private
        def delete(path, params, options = {})
          raw_request(:delete, path, params, options)
        end

        # Makes a REST request to a provided path. This is provided as a convenience for developers who wish to use REST API
        # functionality that is either not documented or is not yet included in the public API, without having to directly
        # handle features such as authentication, paging, fallback hosts, MsgPack and JSON support.
        #
        # @spec RSC19
        #
        # @param method  [Symbol]    The request method to use, such as :get, :post.
        # @param path    [String]    The request path.
        # @param params  [Hash, nil] The parameters to include in the URL query of the request. The parameters depend on the endpoint being queried. See the REST API reference for the available parameters of each endpoint.
        # @param body    [Hash, nil] The JSON body of the request.
        # @param headers [Hash, nil] Additional HTTP headers to include in the request.
        #
        # @return [Ably::Models::HttpPaginatedResponse<>] An {Ably::Models::HttpPaginatedResponse} object returned by the HTTP request, containing an empty or JSON-encodable object.
        def request(method, path, params = {}, body = nil, headers = {}, options = {})
          raise "Method #{method.to_s.upcase} not supported" unless %i(get put patch post delete).include?(method.to_sym)

          response = case method.to_sym
          when :get, :delete
            reauthorize_on_authorization_failure do
              send_request(method, path, params, headers: headers)
            end
          when :post, :patch, :put
            if encoded_body_size(body) > max_frame_size
              raise Ably::Exceptions::MaxFrameSizeExceeded.new("Maximum frame size exceeded #{max_frame_size} bytes.")
            end
            path_with_params = Addressable::URI.new
            path_with_params.query_values = params || {}
            query = path_with_params.query
            reauthorize_on_authorization_failure do
              send_request(method, "#{path}#{"?#{query}" unless query.nil? || query.empty?}", body, headers: headers)
            end
          end

          paginated_options = {
            async_blocking_operations: options.delete(:async_blocking_operations),
          }

          Ably::Models::HttpPaginatedResponse.new(response, path, self, paginated_options)

        rescue Exceptions::ResourceMissing, Exceptions::ForbiddenRequest, Exceptions::ResourceMissing => e
          response = Models::HttpPaginatedResponse::ErrorResponse.new(e.status, e.code, e.message)
          Models::HttpPaginatedResponse.new(response, path, self)
        rescue Exceptions::TokenExpired, Exceptions::UnauthorizedRequest => e
          response = Models::HttpPaginatedResponse::ErrorResponse.new(e.status, e.code, e.message)
          Models::HttpPaginatedResponse.new(response, path, self)
        rescue Exceptions::InvalidRequest, Exceptions::ServerError => e
          response = Models::HttpPaginatedResponse::ErrorResponse.new(e.status, e.code, e.message)
          Models::HttpPaginatedResponse.new(response, path, self)
        end

        # Retrieves an object that represents the current state of the device as a target for push notifications.
        # @spec RSH8
        # @return [Ably::Models::LocalDevice]
        #
        # @note This is unsupported in the Ruby library
        def device
          raise Ably::Exceptions::PushNotificationsNotSupported, 'This device does not support receiving or subscribing to push notifications. The local device object is not unavailable'
        end

        # A {Ably::PubSub::Http::Push} object.
        # @spec RSH7
        # @return [Ably::PubSub::Http::Push]
        def push
          @push ||= Push.new(self)
        end

        # @!attribute [r] uri
        # @return [URI::Generic] Ably REST URI for the {#primary_domain}, used for all requests unless a fallback host is in use
        def uri
          uri_for_host(primary_domain)
        end

        # @!attribute [r] logger
        # @return [Logger] The {Ably::Logger} for this client.
        #                  Configure the log_level with the `:log_level` option, refer to {Client#initialize}
        def logger
          @logger ||= Ably::Logger.new(self, log_level, @custom_logger)
        end

        # @!attribute [r] mime_type
        # @return [String] Mime type used for HTTP requests
        def mime_type
          case protocol
          when :json
            'application/json'
          else
            'application/x-msgpack'
          end
        end

        # Register a message encoder and decoder that implements Ably::Models::MessageEncoders::Base interface.
        # Message encoders are used to encode and decode message payloads automatically.
        # @note Encoders and decoders are processed in the order they are added so the first encoder will be given priority when encoding and decoding
        #
        # @param [Ably::Models::MessageEncoders::Base] encoder
        # @return [void]
        #
        # @api private
        def register_encoder(encoder, options = {})
          encoders << Ably::Models::MessageEncoders.encoder_from(encoder, options)
        end

        # @!attribute [r] protocol_binary?
        # @return [Boolean] True of the transport #protocol communicates with Ably with a binary protocol
        def protocol_binary?
          protocol == :msgpack
        end

        # Connection used to make HTTP requests
        #
        # @param [Hash] options
        # @option options [Boolean] :use_fallback when true, one of the fallback connections is used randomly, see the default {Ably::FALLBACK_HOSTS}
        #
        # @return [Faraday::Connection]
        #
        # @api private
        def connection(options = {})
          if options[:use_fallback]
            fallback_connection
          else
            @connection ||= Faraday.new(uri.to_s, connection_options)
          end
        end

        # Fallback connection used to make HTTP requests.
        # Note, each request uses a random and then subsequent random {Ably::FALLBACK_HOSTS fallback hosts}
        # are used (unless custom fallback hosts are provided with fallback_hosts)
        #
        # @return [Faraday::Connection]
        #
        # @api private
        def fallback_connection
          unless defined?(@fallback_connections) && @fallback_connections
            @fallback_connections = fallback_hosts.shuffle.map { |host| Faraday.new(uri_for_host(host).to_s, connection_options) }
          end
          @fallback_index ||= 0

          @fallback_connections[@fallback_index % @fallback_connections.count].tap do
            @fallback_index += 1
          end
        end

        # Allowable duration for an external auth request
        # For REST client this defaults to request_timeout
        # For Realtime clients this defaults to 250ms less than the realtime_request_timeout
        #   ensuring an auth failure will be triggered before the realtime request timeout fires
        #   which would lead to a misleading error message (connection timeout as opposed to auth request timeout)
        # @api private
        def auth_request_timeout
          if @realtime_client
            @realtime_client.connection.defaults.fetch(:realtime_request_timeout) - 0.25
          else
            http_defaults.fetch(:request_timeout)
          end
        end

        # If the primary host endpoint fails, and a subsequent fallback host succeeds, the fallback
        #   host that succeeded is used for +ClientOption+ +fallback_retry_timeout+ seconds to avoid
        #   retries to known failing hosts for a short period of time.
        # See https://github.com/ably/docs/pull/554, spec id #RSC15f
        #
        # @return [nil, String]  Returns nil (falsey) if the primary host is being used, or the currently used host if a fallback host is currently preferred
        def using_preferred_fallback_host?
          if preferred_fallback_connection && (preferred_fallback_connection.fetch(:expires_at) > Time.now)
            preferred_fallback_connection.fetch(:connection_object).host
          end
        end

        private

        attr_reader :preferred_fallback_connection

        # See #using_preferred_fallback_host? for context
        def set_preferred_fallback_connection(connection)
          @preferred_fallback_connection = if connection == @connection
            # If the succeeded connection is in fact the primary connection (tried after a failed fallback)
            #   then clear the preferred fallback connection
            nil
          else
            {
              expires_at: Time.now + options.fetch(:fallback_retry_timeout),
              connection_object: connection,
            }
          end
        end

        def get_preferred_fallback_connection_object
          preferred_fallback_connection.fetch(:connection_object) if using_preferred_fallback_host?
        end

        # Size in bytes of the request body once serialized for the wire, mirroring {Middleware::Encoder}.
        def encoded_body_size(body)
          if protocol_binary?
            body.to_msgpack.bytesize
          elsif body.kind_of?(String)
            body.bytesize
          else
            begin
              body.to_json.bytesize
            rescue JSON::GeneratorError, EncodingError => e
              raise Ably::Exceptions::UnsupportedDataType.new(
                "Request body cannot be serialized as JSON, it may contain binary data: #{e.message}. " \
                  'Use the MessagePack protocol (use_binary_protocol: true), or Base64-encode binary values.',
                400,
                Ably::Exceptions::Codes::INVALID_MESSAGE_DATA_OR_ENCODING,
                e
              )
            end
          end
        end

        def raw_request(method, path, params = {}, options = {})
          options = options.clone
          if options.delete(:disable_automatic_reauthorize) == true
            send_request(method, path, params, options)
          else
            reauthorize_on_authorization_failure do
              send_request(method, path, params, options)
            end
          end
        end

        # Sends HTTP request to connection end point
        # Connection failures will automatically be reattempted until thresholds are met
        def send_request(method, path, params, options)
          max_retry_count    = http_defaults.fetch(:max_retry_count)
          max_retry_duration = http_defaults.fetch(:max_retry_duration)
          requested_at       = Time.now
          retry_count        = 0
          retry_sequence_id  = nil
          request_id         = SecureRandom.urlsafe_base64(10) if add_request_ids

          preferred_fallback_connection_for_first_request = get_preferred_fallback_connection_object

          begin
            use_fallback = can_fallback_to_alternate_ably_host? && (retry_count > 0)

            conn = if preferred_fallback_connection_for_first_request
              case retry_count
              when 0
                preferred_fallback_connection_for_first_request
              when 1
                # Ensure the root host is used first if the preferred fallback fails, see #RSC15f
                connection(use_fallback: false)
              end
            end || connection(use_fallback: use_fallback) # default to normal connection selection process if not preferred connection set

            conn.send(method, path, params) do |request|
              if add_request_ids
                request.params[:request_id] = request_id
                request.options.context = {} if request.options.context.nil?
                request.options.context[:request_id] = request_id
              end
              if options[:qs_params]
                request.params.merge!(options[:qs_params])
              end
              unless options[:send_auth_header] == false
                request.headers[:authorization] = auth.auth_header
                # RSA7e2
                options[:headers].to_h.merge(auth.extra_auth_headers).map do |key, val|
                  request.headers[key] = val
                end
              end
            end.tap do
              if retry_count > 0
                retry_log_severity = log_retries_as_info ? :info : :warn
                logger.public_send(retry_log_severity) do
                  "Ably::PubSub::Http::Client - Request SUCCEEDED after #{retry_count} #{retry_count > 1 ? 'retries' : 'retry' } for" \
                  " #{method} #{path} #{params} (seq ##{retry_sequence_id}, time elapsed #{(Time.now.to_f - requested_at.to_f).round(2)}s)"
                end
                set_preferred_fallback_connection conn
              end
            end

          rescue *([Faraday::TimeoutError, Ably::Exceptions::ServerError] + FARADAY_CLIENT_OR_SERVER_ERRORS) => error
            retry_sequence_id ||= SecureRandom.urlsafe_base64(4)
            time_passed = Time.now - requested_at

            if can_fallback_to_alternate_ably_host? && (retry_count < max_retry_count) && (time_passed <= max_retry_duration)
              retry_count += 1
              retry_log_severity = log_retries_as_info ? :info : :warn
              logger.public_send(retry_log_severity) { "Ably::PubSub::Http::Client - Retry #{retry_count} for #{method} #{path} #{params} as initial attempt failed (seq ##{retry_sequence_id}): #{error}" }
              retry
            end

            retry_log_severity = log_retries_as_info ? :info : :error
            logger.public_send(retry_log_severity) do
              "Ably::PubSub::Http::Client - Request FAILED after #{retry_count} #{retry_count > 1 ? 'retries' : 'retry' } for" \
              " #{method} #{path} #{params} (seq ##{retry_sequence_id}, time elapsed #{(Time.now.to_f - requested_at.to_f).round(2)}s)"
            end

            case error
              when Faraday::TimeoutError
                raise Ably::Exceptions::ConnectionTimeout.new(error.message, nil, Ably::Exceptions::Codes::CONNECTION_TIMED_OUT, error, { request_id: request_id })
              when *FARADAY_CLIENT_OR_SERVER_ERRORS
                # request_id is also available in the request context
                raise Ably::Exceptions::ConnectionError.new(error.message, nil, Ably::Exceptions::Codes::CONNECTION_FAILED, error, { request_id: request_id })
              else
                raise error
            end
          end
        end

        def reauthorize_on_authorization_failure
          yield
        rescue Ably::Exceptions::TokenExpired => e
          if auth.token_renewable?
            auth.authorize
            yield
          else
            raise e
          end
        end

        def uri_for_host(host)
          port = if use_tls?
            custom_tls_port
          else
            custom_port
          end

          raise ArgumentError, "Custom port must be an Integer or nil" if port && !port.kind_of?(Integer)

          options = {
            scheme: use_tls? ? 'https' : 'http',
            host:   host
          }
          options.merge!(port: port) if port

          URI::Generic.build(options)
        end

        # Return a Hash of connection options to initiate the Faraday::Connection with
        #
        # @return [Hash]
        def connection_options
          @connection_options ||= {
            builder: middleware,
            headers: {
              content_type:       mime_type,
              accept:             mime_type,
              user_agent:         user_agent,
              'X-Ably-Version' => Ably::PROTOCOL_VERSION,
              'Ably-Agent'     => agent
            },
            request: {
              open_timeout: http_defaults.fetch(:open_timeout),
              timeout:      http_defaults.fetch(:request_timeout)
            }
          }
        end

        # Return a Faraday middleware stack to initiate the Faraday::RackBuilder with
        #
        # @see http://mislav.uniqpath.com/2011/07/faraday-advanced-http/
        def middleware
          @middleware ||= Faraday::RackBuilder.new do |builder|
            setup_outgoing_middleware builder

            # Raise exceptions if response code is invalid
            builder.use Ably::PubSub::Http::Middleware::Exceptions

            setup_incoming_middleware builder, logger, fail_if_unsupported_mime_type: true

            if custom_http_adapter
              builder.adapter(*custom_http_adapter)
            else
              # Set Faraday's HTTP adapter with support for HTTP/2
              builder.adapter :typhoeus, http_version: :httpv2_0
            end
          end
        end

        def can_fallback_to_alternate_ably_host?
          fallback_hosts && !fallback_hosts.empty?
        end

        def initialize_default_encoders
          Ably::Models::MessageEncoders.register_default_encoders self, binary_protocol: protocol == :msgpack
        end
      end
    end
  end
end
