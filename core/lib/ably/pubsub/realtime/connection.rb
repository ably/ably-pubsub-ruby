require 'securerandom'

module Ably
  module PubSub
    module Realtime
      # The client's connection to Ably (RTN). State is read without blocking; {#connect},
      # {#close} and {#ping} block until they have a result.
      class Connection
        include EventEmitter

        # RTN27: the connection states.
        STATES = %i[initialized connecting connected disconnected suspended closing closed failed].freeze

        # Connection events: the states and +:update+ (RTN4h).
        EVENTS = (STATES + [:update]).freeze

        extend Ably::Modules::Enum
        # The connection states as an enum, as 2.x had them: each value compares equal to
        # its Symbol (+connection.state == :connected+).
        STATE = ruby_enum('STATE', *STATES)
        EVENT = ruby_enum('EVENT', *EVENTS)

        # @api private
        attr_reader :client, :manager

        # @api private
        def initialize(client)
          @client = client
          @subscriptions = []
          @emitter_mutex = Mutex.new
          @manager = ConnectionManager.new(self, client)
        end

        # The connection state (RTN4d). Inside a listener for one of this connection's
        # state changes, the state that change reports.
        # @return [STATE] compares equal to the state's Symbol
        def state
          viewed = viewed_change
          STATE[viewed ? viewed.fetch(:state) : manager.state]
        end

        # The last error on the connection (RTN25), or nil.
        # @return [Ably::Models::ErrorInfo, nil]
        def error_reason
          viewed = viewed_change
          viewed ? viewed.fetch(:error_reason) : manager.error_reason
        end

        # The connection's id (RTN8), or nil when not connected.
        def id
          manager.id
        end

        # The private connection key (RTN9), or nil.
        def key
          manager.key
        end

        # The ConnectionDetails from the last CONNECTED message, or nil.
        # @return [Ably::Models::ConnectionDetails, nil]
        def details
          manager.details
        end

        # The serial of the next message this connection publishes.
        # @api private
        def serial
          manager.msg_serial
        end

        # Connects (RTN11), blocking until CONNECTED. Returns at once if already connected.
        # Raises if the connection becomes FAILED, SUSPENDED or CLOSED first; keeps waiting
        # through DISCONNECTED, which is transient.
        #
        # @param timeout [Numeric, nil] seconds to wait before raising
        #   {Ably::Exceptions::TimeoutError}; the connection attempt carries on
        # @return [Connection] self
        def connect(timeout: nil, &block)
          reject_block!(:connect, block)
          waiter = Runtime::Waiter.new(client)
          client.io.post { manager.request_connect(waiter) }
          waiter.wait(timeout, 'connect')
          self
        end

        # @api private: starts connecting without waiting (TO3e auto_connect).
        def connect_in_background
          client.io.post { manager.request_connect(nil) }
        end

        # Closes the connection (RTN12), blocking until CLOSED.
        # @return [Connection] self
        def close(timeout: nil, &block)
          reject_block!(:close, block)
          waiter = Runtime::Waiter.new(client)
          client.io.post { manager.request_close(waiter) }
          waiter.wait(timeout, 'close')
          self
        end

        # Sends a heartbeat and waits for its response (RTN13).
        # @return [Float] the round-trip time in seconds
        def ping(timeout: nil, &block)
          reject_block!(:ping, block)
          waiter = Runtime::Waiter.new(client)
          client.io.post { manager.request_ping(waiter) }
          waiter.wait(timeout, 'ping')
        end

        # Calls the block once the connection is in +state+ (RTN26): at once, with nil, if it
        # already is; otherwise once, with the state change, when it next gets there. The
        # block runs on the dispatch thread.
        def when_state(target_state, &block)
          raise ArgumentError, 'a block is required' unless block

          target_state = target_state.to_sym
          client.io.post do
            if manager.state == target_state
              client.dispatcher.dispatch(block, [nil])
            else
              once(target_state, &block)
            end
          end
          nil
        end

        # A key with which another client can recover this connection (RTN16g), or nil when
        # there is nothing to recover.
        # @return [String, nil]
        def create_recovery_key
          manager.create_recovery_key
        end
        alias recovery_key create_recovery_key

        # Checks the internet connection (REC3, RTN17j): fetches the connectivity check URL
        # and looks for "yes". Blocks for one HTTP request.
        # @return [Boolean]
        def internet_up?
          manager.check_connectivity
        end

        # @api private: the resolved options, for code that still reads connection defaults.
        def defaults
          client.options
        end

        # @api private
        def recover_from(context)
          manager.recover_from(context)
        end

        # @api private
        def reset_after_fork
          manager.reset_after_fork
        end

        # @api private: emits a state change to listeners. IO thread only.
        def emit_state_change(change, error_reason)
          view = { self => { state: change.current, error_reason: error_reason } }
          event = change.event || change.current
          emit_event(event, [change], view: view)
        end

        private

        def emitter_dispatcher
          client.dispatcher
        end

        def coerce_event(event)
          name = event.to_sym
          raise ArgumentError, "Unknown connection event #{event.inspect}" unless EVENTS.include?(name)

          name
        end

        def viewed_change
          view = Thread.current[:ably_state_view]
          view && view[self]
        end

        def reject_block!(method, block)
          return unless block

          raise ArgumentError, "Connection##{method} blocks and returns its result; it no longer takes a block"
        end
      end
    end
  end
end
