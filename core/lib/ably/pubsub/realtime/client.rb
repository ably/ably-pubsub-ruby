require 'uri'

module Ably
  module PubSub
    module Realtime
      # A client for Ably's realtime service. Every method that waits on the network blocks
      # until it has a result, then returns it or raises an {Ably::Exceptions::BaseAblyException}.
      # Listeners run on the client's dispatch thread, in the order events occurred.
      #
      # Create one with {Ably::PubSub::Server.create_realtime_client}.
      #
      # @example
      #   client = Ably::PubSub::Server.create_realtime_client(key: 'app.key:secret')
      #   channel = client.channels.get('orders')
      #   channel.subscribe('created') { |message| puts message.data }
      #   channel.publish('created', { id: 42 })
      class Client
        include Ably::Modules::Conversions
        extend Forwardable

        # Defaults for the realtime options, in seconds (TO3l).
        DEFAULTS = {
          disconnected_retry_timeout: 15,
          suspended_retry_timeout: 30,
          channel_retry_timeout: 15,
          realtime_request_timeout: 10,
          websocket_heartbeats_disabled: false,
          auto_connect: true,
          echo_messages: true,
          queue_messages: true,
          close_on_exit: true,
          reconnect_after_fork: true
        }.freeze

        # The options the realtime client takes on top of the HTTP client's.
        REALTIME_OPTIONS = %i[
          auto_connect echo_messages queue_messages recover transport_params
          disconnected_retry_timeout suspended_retry_timeout channel_retry_timeout realtime_request_timeout
          websocket_heartbeats_disabled plugins connectivity_check_url callback_wrapper close_on_exit
          reconnect_after_fork transport_factory clock network_listener
        ].freeze

        # @return [Ably::PubSub::Realtime::Auth]
        attr_reader :auth
        # @return [Ably::PubSub::Realtime::Connection]
        attr_reader :connection
        # @return [Ably::PubSub::Realtime::Channels]
        attr_reader :channels
        # The HTTP client used for REST-style requests (history, time, stats, request).
        # @return [Ably::PubSub::Http::Client]
        attr_reader :rest_client
        # The client's options, with defaults filled in. Durations are in seconds.
        # @return [Hash]
        attr_reader :options
        # @api private
        attr_reader :plugins, :transport_params, :logger

        def_delegators :@rest_client, :encoders, :use_tls?, :protocol, :protocol_binary?, :endpoint,
                       :primary_domain, :custom_port, :custom_tls_port, :log_level, :fallback_hosts

        def self.new(*args, **kwargs, &block)
          raise Ably::Internal.direct_construction_error(
            'Ably::PubSub::Realtime::Client.new', 'Ably::PubSub::Server.create_realtime_client(options)'
          )
        end

        # Applications use {Ably::PubSub::Server.create_realtime_client}, which accepts the same
        # arguments: an options Hash, an API key String, or a token String.
        def initialize(options)
          raise ArgumentError, 'Options Hash is expected' if options.nil?

          options = options.clone
          if options.kind_of?(String)
            options = options.match(Ably::Auth::API_KEY_REGEX) ? { key: options } : { token: options }
          end
          raise ArgumentError, 'Options Hash is expected' unless options.kind_of?(Hash)

          realtime_options = {}
          REALTIME_OPTIONS.each { |name| realtime_options[name] = options.delete(name) if options.key?(name) }

          @rest_client = Ably::Internal.create_http_client(options.merge(realtime_client: self))
          @logger = @rest_client.logger

          resolved = DEFAULTS.merge(realtime_options.reject { |_name, value| value.nil? })
          @transport_params = resolved.delete(:transport_params).to_h.each_with_object({}) do |(key, value), params|
            params[key.to_s] = value.to_s
          end
          @plugins = (resolved.delete(:plugins) || {}).each_with_object({}) { |(name, plugin), all| all[name.to_sym] = plugin }
          @transport_factory = resolved.delete(:transport_factory)
          @clock = resolved.delete(:clock) || Runtime::SystemClock.new
          @callback_wrapper = resolved.delete(:callback_wrapper)
          @recover = resolved[:recover]

          @options = rest_client.options.to_h.merge(resolved).merge(
            http_open_timeout: rest_client.http_defaults.fetch(:open_timeout),
            http_request_timeout: rest_client.http_defaults.fetch(:request_timeout),
            http_max_retry_count: rest_client.http_defaults.fetch(:max_retry_count),
            http_max_retry_duration: rest_client.http_defaults.fetch(:max_retry_duration),
            fallback_hosts: rest_client.fallback_hosts,
            use_binary_protocol: rest_client.protocol_binary?,
            tls: rest_client.use_tls?
          ).freeze

          @activity = Runtime::Activity.new
          @io = Runtime::IOLoop.new(@activity, logger)
          @dispatcher = Runtime::Dispatcher.new(@activity, logger, @callback_wrapper)

          @auth = Ably::PubSub::Realtime::Auth.new(self)
          @channels = Ably::PubSub::Realtime::Channels.new(self)
          @connection = Ably::PubSub::Realtime::Connection.new(self)

          apply_recovery_key
          Lifecycle.register(self)

          connection.connect_in_background if auto_connect?
        end

        # The client's clientId, if it has one (RSA7, RTC17).
        def client_id
          auth.client_id
        end

        # @return [Ably::PubSub::Realtime::Channel]
        def channel(name, channel_options = {})
          channels.get(name, channel_options)
        end

        # Connects, blocking until CONNECTED (see {Connection#connect}).
        def connect(timeout: nil)
          connection.connect(timeout: timeout)
        end

        # Closes the connection, blocking until CLOSED (see {Connection#close}).
        def close(timeout: nil)
          connection.close(timeout: timeout)
        end

        # The server time (RTC6a), from the REST API.
        # @return [Time]
        def time
          rest_client.time
        end

        # Application statistics (RTC5), from the REST API.
        # @return [Ably::Models::PaginatedResult<Ably::Models::Stats>]
        def stats(options = {})
          rest_client.stats(options)
        end

        # A request to the REST API (RTC9).
        # @return [Ably::Models::HttpPaginatedResponse]
        def request(method, path, params = {}, body = nil, headers = {})
          rest_client.request(method, path, params, body, headers)
        end

        # Push administration, through the REST API (RTC13).
        def push
          rest_client.push
        end

        # Publishes to a channel (as {Channel#publish}).
        def publish(channel_name, name, data = nil, attributes = {})
          channels.get(channel_name).publish(name, data, attributes)
        end

        def register_encoder(encoder)
          rest_client.register_encoder encoder
        end

        def device
          raise Ably::Exceptions::PushNotificationsNotSupported,
                'This device does not support receiving or subscribing to push notifications'
        end

        def auto_connect?
          options.fetch(:auto_connect)
        end

        def echo_messages
          options.fetch(:echo_messages)
        end

        def queue_messages
          options.fetch(:queue_messages)
        end

        def recover
          @recover
        end

        # @api private
        attr_reader :clock, :io, :dispatcher, :activity, :callback_wrapper

        # @api private
        def transport_factory
          @transport_factory ||= Ably::PubSub::Realtime::WebsocketTransport.new(logger: logger)
        end

        # @api private: the recovery key is used once, on the first connection (RTN16k).
        def disable_automatic_connection_recovery
          @recover = nil
        end

        # @api private
        def uri_for_host(host)
          port = use_tls? ? custom_tls_port : custom_port
          raise ArgumentError, 'Custom port must be an Integer or nil' if port && !port.kind_of?(Integer)

          build = { scheme: use_tls? ? 'wss' : 'ws', host: host }
          build[:port] = port if port
          URI::Generic.build(build)
        end

        # @api private: runs +block+ on a new helper thread (a token request, a connectivity
        # check), which counts as busy for {#wait_until_idle} until it blocks or ends.
        def run_helper(name, &block)
          thread = Thread.new do
            begin
              block.call
            rescue StandardError => e
              logger.error { "#{name}: #{e.class}: #{e.message}" }
            end
          end
          thread.name = name
          thread.report_on_exception = false
          activity.track_helper(thread)
          thread
        end

        # @api private: after a fork, the child has none of the parent's threads.
        def reset_after_fork
          @io.reset_after_fork
          @dispatcher.reset_after_fork
          @clock.reset_after_fork if @clock.respond_to?(:reset_after_fork)
          @activity = Runtime::Activity.new
          @io.instance_variable_set(:@activity, @activity)
          @dispatcher.instance_variable_set(:@activity, @activity)
          connection.reset_after_fork
        end

        private

        # Waits until the command queue, the IO thread and the dispatch queue are all idle:
        # the specifications' "process pending events". An IO thread waiting only on a timer
        # or on the transport counts as idle. Returns true if idle within +timeout+ seconds.
        def wait_until_idle(timeout: 5)
          @activity.wait_until_idle(timeout)
        end

        def apply_recovery_key
          return if @recover.nil? || @recover.to_s.empty?

          context = RecoveryKeyContext.from_json(@recover, logger)
          if context
            channels.set_channel_serials(context.channel_serials) # RTN16j
            connection.recover_from(context) # RTN16f
          else
            @recover = nil # RTN16f1
          end
        end
      end
    end
  end
end
