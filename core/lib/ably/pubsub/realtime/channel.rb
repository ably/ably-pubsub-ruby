require 'base64'

module Ably
  module PubSub
    module Realtime
      # A realtime channel (RTL). State is read without blocking; {#attach}, {#detach},
      # {#publish} and {#subscribe} block until they have a result. Listeners run on the
      # client's dispatch thread.
      class Channel
        include EventEmitter
        include Ably::Modules::Conversions

        # RTL2: the channel states.
        STATES = %i[initialized attaching attached detaching detached suspended failed].freeze
        EVENTS = (STATES + [:update]).freeze

        extend Ably::Modules::Enum
        # The channel states as an enum, as 2.x had them: each value compares equal to its
        # Symbol (+channel.state == :attached+).
        STATE = ruby_enum('STATE', *STATES)
        EVENT = ruby_enum('EVENT', *EVENTS)

        # TR3: ProtocolMessage flags, by bit.
        FLAGS = {
          has_presence: 0, has_backlog: 1, resumed: 2, transient: 4, attach_resume: 5, has_objects: 7,
          presence: 16, publish: 17, subscribe: 18, presence_subscribe: 19,
          annotation_publish: 21, annotation_subscribe: 22, object_subscribe: 24, object_publish: 25
        }.freeze

        # The modes the server can grant, by flag bit (TB2d, TR3). Bit 18 reads back as
        # +:message_subscribe+ (RTL4m1); in ChannelOptions it is +:subscribe+.
        MODES = {
          presence: 16, publish: 17, message_subscribe: 18, presence_subscribe: 19,
          annotation_publish: 21, annotation_subscribe: 22, object_subscribe: 24, object_publish: 25
        }.freeze

        MODE_ALIASES = { subscribe: :message_subscribe }.freeze

        # ChannelProperties (RTL15).
        class ChannelProperties
          # RTL15c
          attr_accessor :attach_serial
          # RTL15b
          attr_accessor :channel_serial

          def initialize
            @attach_serial = nil
            @channel_serial = nil
          end
        end

        # @return [String]
        attr_reader :name
        # @return [Ably::PubSub::Realtime::Client]
        attr_reader :client
        # @return [ChannelProperties]
        attr_reader :properties
        # @return [Ably::Models::ChannelOptions]
        attr_reader :options
        # Params the server granted on the last ATTACHED (RTL4k1).
        attr_reader :params

        # @api private
        def initialize(client, name, channel_options = {})
          name = ensure_utf_8(:name, name)
          @client = client
          @name = name
          @options = Ably::Models::ChannelOptions(channel_options)
          @state = :initialized
          @error_reason = nil
          @properties = ChannelProperties.new
          @modes = nil
          @params = {}
          @subscriptions = []
          @emitter_mutex = Mutex.new
          @messages = MessageEmitter.new(self)
          @attach_waiters = []
          @detach_waiters = []
          @next_operation = nil
          @attach_timer = nil
          @detach_timer = nil
          @retry_timer = nil
          @retry_count = 0
          @state_before_detach = nil
          @base_payload = nil
          @last_message_id = nil
          @decode_failure_recovering = false
          @presence = Ably::PubSub::Realtime::Presence.new(self)
          @annotations = Ably::PubSub::Realtime::Annotations.new(self)
        end

        # The channel state (RTL2b). Inside a listener for one of this channel's state
        # changes, the state that change reports.
        # @return [STATE] compares equal to the state's Symbol
        def state
          viewed = viewed_change
          STATE[viewed ? viewed.fetch(:state) : @state]
        end

        # @api private: the state as a Symbol, for the library's own comparisons.
        def raw_state
          @state
        end

        # The last error on the channel (RTL24), or nil.
        def error_reason
          viewed = viewed_change
          viewed ? viewed.fetch(:error_reason) : @error_reason
        end

        # The modes the server granted on the last ATTACHED (RTL4m), or nil before then.
        # @return [Array<Symbol>, nil]
        def modes
          @modes
        end

        # @return [Ably::PubSub::Realtime::Presence]
        attr_reader :presence

        # @return [Ably::PubSub::Realtime::Annotations]
        attr_reader :annotations

        # Attaches (RTL4), blocking until ATTACHED. Returns at once if already attached.
        # Raises {Ably::Exceptions::ChannelInactive} if the channel becomes DETACHED,
        # SUSPENDED or FAILED first (RTL4d), or if the connection can't attach (RTL4b).
        # @return [Channel] self
        def attach(timeout: nil, &block)
          reject_block!(:attach, block)
          waiter = Runtime::Waiter.new(client)
          client.io.post { request_attach(waiter) }
          waiter.wait(timeout, "attach to channel '#{name}'")
          self
        end

        # Detaches (RTL5), blocking until DETACHED.
        # @return [Channel] self
        def detach(timeout: nil, &block)
          reject_block!(:detach, block)
          waiter = Runtime::Waiter.new(client)
          client.io.post { request_detach(waiter) }
          waiter.wait(timeout, "detach from channel '#{name}'")
          self
        end

        # Publishes one message (+name+ and +data+, or a Message or Hash) or an Array of them
        # as one ProtocolMessage (RTL6i), blocking until Ably acknowledges it.
        #
        # @return [Ably::Models::PublishResult] the serials of the published messages (RTL6j)
        def publish(name, data = nil, attributes = {}, timeout: nil, &block)
          reject_block!(:publish, block)
          params = nil
          if name.kind_of?(Array) || name.kind_of?(Ably::Models::Message)
            params = data if data.kind_of?(Hash) # RTL6k
            data = nil
          end
          messages = build_messages(name, data, attributes)
          payload = messages.map { |message| encode_for_publish(message) }
          check_message_size!(payload)

          protocol_message = { action: :message, channel: name_for_wire, messages: payload }
          protocol_message[:params] = stringify_params(params) if params && !params.empty?
          result = send_and_wait(protocol_message, timeout, 'publish')
          Ably::Models::PublishResult.new(publish_result_attributes(result))
        end

        # Registers a listener for messages (RTL7), optionally only those with one of
        # +names+ or matching an {Ably::Models::MessageFilter} (RTL22), then attaches
        # (RTL7g) and blocks until ATTACHED, unless +attach_on_subscribe+ is false. The
        # listener stays registered if the attach fails, and the error is raised.
        # @return [Ably::Subscription]
        def subscribe(*names, timeout: nil, &block)
          raise ArgumentError, 'a block is required' unless block

          filter = names.first.kind_of?(Ably::Models::MessageFilter) ? names.shift : nil
          subscription = @messages.add(names.flatten.map(&:to_s), block, filter)
          implicit_attach(timeout) if options.attach_on_subscribe
          subscription
        end

        # Removes message listeners (RTL8): the given block or subscription, for +names+ or
        # all names; with nothing, every listener.
        def unsubscribe(*names, &block)
          target = names.last.kind_of?(Ably::Subscription) ? names.pop : nil
          @messages.remove(names.flatten.map(&:to_s), target || block)
          nil
        end

        # Message history (RTL10), from the REST API. +until_attach: true+ bounds it at the
        # attach (RTL10b), and needs the channel ATTACHED.
        # @return [Ably::Models::PaginatedResult<Ably::Models::Message>]
        def history(options = {})
          options = options.dup
          if options.delete(:until_attach)
            unless @state == :attached
              raise Ably::Exceptions::InvalidRequest.new('option :until_attach is invalid as the channel is not attached', 400, 40000)
            end

            options[:fromSerial] = properties.attach_serial # RTL10b
          end
          rest_channel.history(options)
        end

        # A message by serial (RTL28), from the REST API.
        def get_message(serial)
          rest_channel.get_message(serial)
        end

        # The versions of a message (RTL31), from the REST API.
        def get_message_versions(serial, params = {})
          rest_channel.get_message_versions(serial, params)
        end

        # RTL32: update, delete, append and patch a message over the realtime connection.
        # @return [Ably::Models::UpdateDeleteResult]
        def update_message(message, operation = nil, params = {}, timeout: nil)
          send_message_action(message, :message_update, operation, params, timeout)
        end

        def delete_message(message, operation = nil, params = {}, timeout: nil)
          send_message_action(message, :message_delete, operation, params, timeout)
        end

        def append_message(message, operation = nil, params = {}, timeout: nil)
          send_message_action(message, :message_append, operation, params, timeout)
        end

        def patch_message(message, operation = nil, params = {}, timeout: nil)
          if options.cipher
            # RTL32g, RSL15h
            raise Ably::Exceptions::InvalidRequest.new('patch_message is not supported on encrypted channels', 400, 40000)
          end

          send_message_action(message, :message_patch, operation, params, timeout)
        end

        # Sets the channel options (RTL16). If the params or modes change while ATTACHED or
        # ATTACHING, reattaches and blocks until ATTACHED (RTL16a).
        def set_options(channel_options = nil, timeout: nil, **keyword_options)
          channel_options = keyword_options if channel_options.nil?
          new_options = Ably::Models::ChannelOptions(channel_options)
          waiter = Runtime::Waiter.new(client)
          client.io.post do
            reattach = needs_reattach?(new_options)
            @options = new_options
            if reattach && %i[attached attaching].include?(@state)
              @attach_waiters << waiter
              transition(:attaching) if @state == :attached # RTL16a
              send_attach
            else
              waiter.complete
            end
          end
          waiter.wait(timeout, "set options on channel '#{name}'")
          nil
        end
        alias options= set_options

        # Calls the block once the channel is in +state+ (RTL25): at once, with nil, if it
        # already is; otherwise once, with the state change.
        def when_state(target_state, &block)
          raise ArgumentError, 'a block is required' unless block

          target_state = target_state.to_sym
          client.io.post do
            if @state == target_state
              client.dispatcher.dispatch(block, [nil])
            else
              once(target_state, &block)
            end
          end
          nil
        end

        # The channel's status from the REST API (RSL8).
        def status
          rest_channel.status
        end

        def push
          rest_channel.push
        end

        # @api private
        def rest_channel
          client.rest_client.channels.get(name, rest_channel_options)
        end

        # ---- IO thread -------------------------------------------------------------------

        # @api private
        def request_attach(waiter)
          case @state
          when :attached
            waiter&.complete # RTL4a
            return
          when :attaching
            @attach_waiters << waiter if waiter
            @next_operation = nil if @next_operation == :detach && waiter
            return
          when :detaching
            @attach_waiters << waiter if waiter
            @next_operation = :attach # RTL4h
            return
          end

          connection_state = client.connection.manager.state
          if %i[closing closed suspended failed].include?(connection_state)
            waiter&.fail Ably::Exceptions::InvalidState.new(
              "Cannot attach channel '#{name}': the connection is #{connection_state}", 400, 90001
            ) # RTL4b
            return
          end

          @error_reason = nil if @state == :failed # RTL4g
          @attach_waiters << waiter if waiter
          start_attach
        end

        # @api private
        def request_detach(waiter)
          case @state
          when :initialized, :detached
            waiter&.complete # RTL5a
          when :failed
            waiter&.fail Ably::Exceptions::InvalidState.new("Cannot detach channel '#{name}': it is failed", 400, 90001) # RTL5b
          when :suspended
            cancel_retry
            transition(:detached) # RTL5j
            waiter&.complete
          when :detaching
            @detach_waiters << waiter if waiter
            @next_operation = nil if @next_operation == :attach
          when :attaching
            @detach_waiters << waiter if waiter
            if client.connection.manager.state == :connected
              @next_operation = :detach # RTL5i
            else
              finish_detach_without_server(waiter) # RTL5l
            end
          when :attached
            @detach_waiters << waiter if waiter
            if client.connection.manager.state == :connected
              start_detach # RTL5d
            else
              finish_detach_without_server(waiter) # RTL5l
            end
          end
        end

        # @api private
        def handle_protocol_message(message)
          action = message.action.to_sym
          previous_serial = properties.channel_serial
          update_channel_serial(message, action)
          @serial_before_message = previous_serial
          case action
          when :attached then handle_attached(message)
          when :detached then handle_detached(message)
          when :error then handle_error(message)
          when :message then handle_messages(message)
          when :presence then presence.handle_presence(message) if @state == :attached
          when :sync then presence.handle_sync(message)
          when :annotation then annotations.handle_annotations(message) if @state == :attached
          end
        end

        # @api private: RTL3d.
        def connection_connected(_resumed)
          case @state
          when :attached, :suspended
            cancel_retry
            transition(:attaching) # RTL3d
            send_attach
          when :attaching
            send_attach
          when :detaching
            send_detach # RTN19b
          end
        end

        # @api private: RTL3c.
        def connection_suspended(error)
          cancel_retry
          return unless %i[attaching attached].include?(@state)

          cancel_timers
          transition(:suspended, reason: error)
          fail_attach_waiters(channel_error(error, 'suspended'))
        end

        # @api private: RTL3a.
        def connection_failed(error)
          cancel_retry
          return unless %i[attaching attached detaching].include?(@state)

          cancel_timers
          @error_reason = error
          transition(:failed, reason: error)
          fail_attach_waiters(channel_error(error, 'failed'))
          fail_detach_waiters(channel_error(error, 'failed'))
        end

        # @api private: RTL3b.
        def connection_closed(error)
          cancel_retry
          return unless %i[attaching attached detaching].include?(@state)

          cancel_timers
          transition(:detached, reason: nil)
          fail_attach_waiters(channel_error(error, 'detached'))
          complete_detach_waiters
        end

        # @api private: RTN11d.
        def reinitialize
          cancel_timers
          cancel_retry
          @error_reason = nil
          return if @state == :initialized

          transition(:initialized)
        end

        # @api private
        def prepare_after_fork
          @attach_waiters = []
          @detach_waiters = []
          @attach_timer = @detach_timer = @retry_timer = nil
          @properties.channel_serial = nil
          @state = :attaching if %i[attached attaching].include?(@state)
        end

        # @api private: RTL13c.
        def cancel_retry
          @retry_timer&.cancel
          @retry_timer = nil
        end

        # @api private: emits an UPDATE with the channel's state unchanged (RTP17e).
        def emit_update(reason, resumed: true)
          emit_change(@state, @state, reason, event: :update, resumed: resumed)
        end

        # @api private: for presence and annotations (RTP6d, RTAN4d).
        def attach_implicitly(timeout)
          implicit_attach(timeout)
        end

        # @api private: for presence and annotations.
        def send_and_wait(protocol_message, timeout, description)
          waiter = Runtime::Waiter.new(client)
          client.io.post { submit_message(protocol_message, waiter) }
          waiter.wait(timeout, description)
        end

        # @api private: RTL6c, on the IO thread.
        def submit_message(protocol_message, waiter)
          if %i[suspended failed].include?(@state)
            waiter.fail Ably::Exceptions::ChannelInactive.new(
              "Cannot publish to channel '#{name}': it is #{@state}", 400, 90001
            ) # RTL6c4
            return
          end
          client.connection.manager.send_message(protocol_message, waiter)
        end

        # @api private
        def name_for_wire
          name
        end

        # @api private: emits a state change. IO thread only.
        def emit_state_change(change)
          view = { self => { state: change.current, error_reason: @error_reason } }
          emit_event(change.event || change.current, [change], view: view)
        end

        # @api private: RTS3c.
        def update_options_from_get(channel_options)
          new_options = Ably::Models::ChannelOptions(channel_options)
          if needs_reattach?(new_options) && %i[attached attaching].include?(@state)
            raise Ably::Exceptions::InvalidRequest.new(
              "Options that change params or modes on channel '#{name}' need a reattach: use Channel#set_options", 400, 40000
            )
          end

          @options = new_options
        end

        # @api private
        def deliver_message(message)
          # RTL7f: with echo_messages off, drop this connection's own messages should the
          # server send them.
          return if !client.options[:echo_messages] && message.connection_id && message.connection_id == client.connection.id

          @messages.emit(message)
        end

        # @api private: for the RTL18 recovery tests.
        def clear_last_payload_message_id
          @last_message_id = nil
        end

        private

        def start_attach(reason: nil)
          cancel_retry
          transition(:attaching, reason: reason) unless @state == :attaching
          send_attach if client.connection.manager.state == :connected # RTL4i
        end

        def send_attach
          message = { action: :attach, channel: name_for_wire }
          message[:channel_serial] = properties.channel_serial if properties.channel_serial # RTL4c1
          params = options.params
          message[:params] = stringify_params(params) if params && !params.empty? # RTL4k
          flags = mode_flags
          message[:flags] = flags if flags.positive? # RTL4l
          return unless client.connection.manager.write(message)

          @attach_timer&.cancel
          @attach_timer = schedule(client.options.fetch(:realtime_request_timeout)) { attach_timed_out }
        end

        def attach_timed_out
          @attach_timer = nil
          return unless @state == :attaching

          error = Ably::Models::ErrorInfo.new(
            code: 90007, status_code: 408, message: "Channel '#{name}' attach timeout: no ATTACHED within realtime_request_timeout"
          )
          suspend_and_retry(error) # RTL4f
        end

        # RTL13b: SUSPENDED, reattaching after the RTB1 delay.
        def suspend_and_retry(error)
          cancel_timers
          transition(:suspended, reason: error)
          fail_attach_waiters(channel_error(error, 'suspended'))
          schedule_retry
        end

        def schedule_retry
          cancel_retry
          @retry_count += 1
          delay = Backoff.retry_delay(client.options.fetch(:channel_retry_timeout), @retry_count)
          @retry_timer = schedule(delay) do
            @retry_timer = nil
            next unless @state == :suspended && client.connection.manager.state == :connected # RTL13c

            transition(:attaching)
            send_attach
          end
        end

        def start_detach
          @state_before_detach = @state
          transition(:detaching)
          send_detach
        end

        def send_detach
          return unless client.connection.manager.write(action: :detach, channel: name_for_wire)

          @detach_timer&.cancel
          @detach_timer = schedule(client.options.fetch(:realtime_request_timeout)) { detach_timed_out }
        end

        def detach_timed_out
          @detach_timer = nil
          return unless @state == :detaching

          error = Ably::Models::ErrorInfo.new(code: 90007, status_code: 408, message: "Channel '#{name}' detach timeout: no DETACHED within realtime_request_timeout")
          previous = @state_before_detach || :attached
          transition(previous, reason: error) # RTL5f
          fail_detach_waiters(channel_error(error, 'detach timed out'))
        end

        def finish_detach_without_server(_waiter)
          cancel_timers
          transition(:detached)
          fail_attach_waiters(channel_error(nil, 'detached'))
          complete_detach_waiters
        end

        def handle_attached(message)
          resumed = flag?(message, :resumed)
          case @state
          when :attaching, :suspended
            @attach_timer&.cancel
            @attach_timer = nil
            cancel_retry
            @retry_count = 0
            apply_attached(message, resumed)
            transition(:attached, reason: message.error, resumed: resumed, has_backlog: flag?(message, :has_backlog))
            complete_attach_waiters
            presence.channel_attached(flag?(message, :has_presence), resumed)
            if @next_operation == :detach
              @next_operation = nil
              start_detach
            end
          when :attached
            apply_attached(message, resumed)
            # RTL12
            unless resumed
              emit_change(:attached, :attached, message.error, event: :update, resumed: resumed,
                                                               has_backlog: flag?(message, :has_backlog))
            end
            complete_attach_waiters
            presence.channel_attached(flag?(message, :has_presence), resumed) unless resumed
          when :detaching
            send_detach # RTL5k
          when :detached
            transition(:detaching)
            send_detach # RTL5k
          end
        end

        def apply_attached(message, resumed)
          properties.attach_serial = message.channel_serial unless resumed # RTL15c
          @modes = modes_from_flags(message.flags) # RTL4m
          @params = message.attributes[:params] ? message.attributes[:params].to_h.each_with_object({}) { |(k, v), h| h[k.to_s] = v } : {}
        end

        def handle_detached(message)
          error = message.error
          case @state
          when :detaching
            @detach_timer&.cancel
            @detach_timer = nil
            transition(:detached, reason: error)
            complete_detach_waiters
            if @next_operation == :attach
              @next_operation = nil
              start_attach
            end
          when :attached, :suspended
            # RTL13a: reattach at once.
            cancel_retry
            transition(:attaching, reason: error)
            send_attach
          when :attaching
            # RTL13b
            @attach_timer&.cancel
            @attach_timer = nil
            suspend_and_retry(error || Ably::Models::ErrorInfo.new(code: 90001, status_code: 500, message: 'Channel detached by the server'))
          end
        end

        # RTL14
        def handle_error(message)
          error = message.error
          cancel_timers
          cancel_retry
          @error_reason = error
          transition(:failed, reason: error)
          fail_attach_waiters(channel_error(error, 'failed'))
          fail_detach_waiters(channel_error(error, 'failed'))
        end

        def handle_messages(message)
          return unless @state == :attached # RTL17

          message.messages.each_with_index do |msg, index|
            begin
              decode_message(msg, message, index)
            rescue DeltaDecodeError => e
              recover_from_delta_failure(e, message, index)
              return
            end
            deliver_message(msg)
          end
        end

        # A vcdiff delta couldn't be applied (RTL18, RTL20).
        class DeltaDecodeError < StandardError
          attr_reader :code

          def initialize(message, code = 40018)
            super(message)
            @code = code
          end
        end

        def decode_message(message, protocol_message, _index)
          attributes = message.attributes.to_h.dup
          encoding = attributes[:encoding].to_s.split('/')
          data = attributes[:data]
          original_encoding = attributes[:encoding]

          if encoding.last == 'base64' && data.kind_of?(String)
            data = Base64.decode64(data) # RTL19a
            encoding.pop
          end

          if encoding.last == 'vcdiff'
            data = apply_delta(message, data)
            encoding.pop
          end

          @base_payload = data # RTL19b, RTL19c
          @last_message_id = message.id # RTL20

          attributes[:data] = data
          attributes[:encoding] = encoding.empty? ? nil : encoding.join('/')
          message.__send__(:set_attributes_object, attributes)
          message.decode(client.encoders, options) do |error, error_message|
            client.logger.error { "Channel '#{name}': #{error_message}" }
          end
          message
        rescue Ably::Exceptions::CipherError, Ably::Exceptions::EncoderError => e
          client.logger.error { "Channel '#{name}': could not decode message #{message.id rescue '?'}: #{e.message}" }
          message
        ensure
          _ = protocol_message
        end

        def apply_delta(message, delta)
          plugin = client.plugins[:vcdiff]
          unless plugin
            raise DeltaDecodeError.new("Channel '#{name}': a vcdiff delta arrived but no vcdiff plugin is configured")
          end

          extras = message.extras
          delta_from = extras && (extras['delta'] || extras[:delta])
          from_id = delta_from && (delta_from['from'] || delta_from[:from])
          if @last_message_id.nil? || from_id != @last_message_id
            raise DeltaDecodeError.new("Channel '#{name}': delta reference #{from_id.inspect} does not match the last message #{@last_message_id.inspect}") # RTL20
          end

          base = @base_payload.kind_of?(String) ? @base_payload : @base_payload.to_s
          begin
            plugin.decode(delta.kind_of?(String) ? delta.b : delta, base.b)
          rescue StandardError => e
            raise DeltaDecodeError.new("Channel '#{name}': vcdiff decode failed: #{e.message}")
          end
        end

        # RTL18: log 40018, discard, and reattach from the last good serial.
        def recover_from_delta_failure(error, _protocol_message, _index)
          client.logger.error { "#{error.message} (code 40018)" }
          # RTL18c: resume from the last message processed, not the one that failed.
          properties.channel_serial = @serial_before_message
          reason = Ably::Models::ErrorInfo.new(code: 40018, status_code: 400, message: error.message)
          transition(:attaching, reason: reason)
          send_attach
        end

        def update_channel_serial(message, action)
          return unless %i[message presence annotation object attached].include?(action)
          return unless message.channel_serial
          # Messages that arrive while not attached are discarded (RTL17), so their
          # serials are not the point to resume from.
          return if action != :attached && @state != :attached

          properties.channel_serial = message.channel_serial # RTL15b
        end

        def transition(new_state, reason: nil, resumed: false, has_backlog: nil)
          previous = @state
          @state = new_state
          properties.channel_serial = nil if %i[detached failed].include?(new_state) # RTL15b2
          @error_reason = reason if reason && %i[failed suspended].include?(new_state)
          @error_reason = reason if new_state == :attached # RTL4c: cleared unless ATTACHED carries an error
          emit_change(new_state, previous, reason, event: new_state, resumed: resumed, has_backlog: has_backlog)
          presence.channel_state_changed(new_state, reason)
        end

        def emit_change(current, previous, reason, event:, resumed: false, has_backlog: nil)
          change = Ably::Models::ChannelStateChange.new(
            current: current, previous: previous, event: event, reason: reason, resumed: resumed, has_backlog: has_backlog
          )
          client.logger.debug { "Channel '#{name}': #{previous} -> #{current}#{event == :update ? ' (update)' : ''}" }
          emit_state_change(change)
        end

        def complete_attach_waiters
          waiters = @attach_waiters
          @attach_waiters = []
          waiters.each(&:complete)
        end

        def fail_attach_waiters(error)
          waiters = @attach_waiters
          @attach_waiters = []
          waiters.each { |waiter| waiter.fail(error) }
        end

        def complete_detach_waiters
          waiters = @detach_waiters
          @detach_waiters = []
          waiters.each(&:complete)
        end

        def fail_detach_waiters(error)
          waiters = @detach_waiters
          @detach_waiters = []
          waiters.each { |waiter| waiter.fail(error) }
        end

        def cancel_timers
          @attach_timer&.cancel
          @detach_timer&.cancel
          @attach_timer = @detach_timer = nil
        end

        def schedule(seconds, &block)
          timer = nil
          timer = client.clock.schedule((seconds * 1000).round) do
            client.io.post { block.call unless timer.respond_to?(:cancelled) && timer.cancelled }
          end
        end

        def channel_error(error_info, state_word)
          error_info ||= Ably::Models::ErrorInfo.new(code: 90001, status_code: 400, message: "Channel '#{name}' is #{state_word}")
          Ably::Exceptions::ChannelInactive.new(
            error_info.message, error_info.status_code, error_info.code, error_info
          )
        end

        def flag?(message, name)
          message.flags & (1 << FLAGS.fetch(name)) != 0
        end

        def mode_flags
          Array(options.modes).reduce(0) do |flags, mode|
            mode = MODE_ALIASES.fetch(mode.to_sym, mode.to_sym)
            bit = MODES[mode]
            bit ? flags | (1 << bit) : flags
          end
        end

        def modes_from_flags(flags)
          MODES.select { |_mode, bit| flags & (1 << bit) != 0 }.keys
        end

        def needs_reattach?(new_options)
          new_params = new_options.params || {}
          new_modes = Array(new_options.modes).map(&:to_sym)
          return false if new_params.empty? && new_modes.empty?

          new_params != (options.params || {}) || new_modes != Array(options.modes).map(&:to_sym)
        end

        def implicit_attach(timeout)
          case @state
          when :initialized, :detaching, :detached, :attaching
            attach(timeout: timeout)
          end
        end

        def build_messages(name, data, attributes)
          messages = if name.kind_of?(Array)
            name.map { |item| Ably::Models::Message(ensure_supported_name_and_payload(item, nil, {})) }
          else
            [Ably::Models::Message(ensure_supported_name_and_payload(name, data, attributes.dup))]
          end
          messages.each { |message| check_client_id!(message.client_id) }
          messages
        end

        # RTL6g3, RSA7
        def check_client_id!(message_client_id)
          return if message_client_id.nil?

          if message_client_id == '*'
            raise Ably::Exceptions::IncompatibleClientId.new('Wildcard client_id is reserved and cannot be used when publishing messages')
          end
          return if client.auth.can_assume_client_id?(message_client_id)

          raise Ably::Exceptions::IncompatibleClientId.new(
            "Cannot publish with client_id '#{message_client_id}' as it is incompatible with the current configured client_id '#{client.client_id}'"
          )
        end

        def encode_for_publish(message)
          Ably::Models::Message(message.as_json).tap { |encoded| encoded.encode(client.encoders, options) }.as_json
        end

        def check_message_size!(payload)
          max = client.connection.manager.details&.max_message_size || client.rest_client.max_message_size || 65_536
          size = payload.sum { |message| Ably::Models::Message(message).size }
          return unless size > max

          raise Ably::Exceptions::MaxMessageSizeExceeded.new("Maximum message size exceeded #{max} bytes.", 400, 40009)
        end

        def stringify_params(params)
          params.each_with_object({}) { |(key, value), out| out[key.to_s] = value.to_s }
        end

        def publish_result_attributes(result)
          return { serials: [] } if result.nil?

          serials = result.respond_to?(:[]) && !result.kind_of?(Array) ? (result[:serials] || result['serials']) : nil
          { serials: Array(serials) }
        end

        def send_message_action(message, action, operation, params, timeout)
          message = Ably::Models::Message(message)
          if message.serial.to_s.empty?
            raise Ably::Exceptions::InvalidRequest.new('Message serial is required. Ensure the message has a serial field.', 400, 40003)
          end

          # MPD3: validated before anything is sent.
          wire_patches = message.patches.encode_for_wire(binary_protocol: client.protocol_binary?) if message.patches

          attributes = message.as_json
          attributes.delete('patches')
          attributes['action'] = Ably::Models::Message::ACTION(action).to_i
          if operation
            attributes['version'] = operation.respond_to?(:as_json) ? operation.as_json : operation
          end
          wire = Ably::Models::Message.new(attributes).tap { |encoded| encoded.encode(client.encoders, options) }.as_json
          wire['patches'] = wire_patches if wire_patches # RTL32f
          protocol_message = { action: :message, channel: name_for_wire, messages: [wire] }
          protocol_message[:params] = stringify_params(params) if params && !params.empty?
          result = send_and_wait(protocol_message, timeout, action.to_s.tr('_', ' '))
          serial = Array(publish_result_attributes(result)[:serials]).first
          Ably::Models::UpdateDeleteResult.new(version_serial: serial)
        end

        def rest_channel_options
          { cipher: options.cipher }.compact
        end

        def viewed_change
          view = Thread.current[:ably_state_view]
          view && view[self]
        end

        def emitter_dispatcher
          client.dispatcher
        end

        def coerce_event(event)
          name = event.to_sym
          raise ArgumentError, "Unknown channel event #{event.inspect}" unless EVENTS.include?(name)

          name
        end

        def reject_block!(method, block)
          return unless block

          raise ArgumentError, "Channel##{method} blocks and returns its result; it no longer takes a block"
        end

        # Message listeners, by name or filter.
        class MessageEmitter
          # +key+ gives the value of an item that a listener's names are matched against:
          # a message's name, an annotation's type (RTAN4c), a presence message's action
          # (RTP6b).
          def initialize(channel, key: ->(message) { message.name.to_s })
            @channel = channel
            @key = key
            @mutex = Mutex.new
            @listeners = []
          end

          def add(names, block, filter)
            subscription = Ably::Subscription.new(self, names, block, filter: filter && ->(message) { filter.matches?(message) })
            @mutex.synchronize { @listeners << subscription }
            subscription
          end

          def remove(names, target)
            @mutex.synchronize do
              @listeners.reject! do |subscription|
                next false if target && !(subscription.equal?(target) || subscription.callback.equal?(target))
                next true if names.empty?

                remaining = subscription.events - names
                if subscription.events.empty?
                  false
                elsif remaining.empty?
                  true
                else
                  subscription.events.replace(remaining)
                  false
                end
              end
            end
          end

          def emit(message)
            matched = @mutex.synchronize do
              key = @key.call(message)
              @listeners.select { |subscription| subscription.matches?(key, [message]) }
            end
            matched.each { |subscription| @channel.client.dispatcher.dispatch(subscription.callback, [message]) }
          end

          private

          def remove_subscription(subscription)
            @mutex.synchronize { @listeners.delete(subscription) }
          end
        end
      end
    end
  end
end
