module Ably
  module PubSub
    module Realtime
      # The presence of a realtime channel (RTP). +enter+, +update+ and +leave+ (and their
      # +_client+ forms) block until the server acknowledges the message; +get+ blocks
      # until the channel is attached and, by default, the presence sync is complete.
      # Listeners run on the client's dispatch thread.
      class Presence
        include Ably::Modules::Conversions

        # Sentinel for an omitted +data+ argument to {#leave} (RTP10a).
        NOT_GIVEN = Object.new.freeze
        private_constant :NOT_GIVEN

        # Compares presence messages for newness (RTP2b).
        module Newness
          module_function

          # True if +message+ was not published by its connection: a server-synthesized
          # LEAVE (RTP2b1).
          def synthesized?(message)
            id = message.attributes[:id] || safe_id(message)
            connection_id = message.connection_id
            !(id && connection_id && id.start_with?(connection_id))
          end

          # True if +existing+ is newer than +incoming+, so +incoming+ is discarded (RTP2a).
          def existing_newer?(existing, incoming)
            if synthesized?(existing) || synthesized?(incoming)
              # RTP2b1, RTP2b1a: equal timestamps make the incoming message newer.
              return timestamp_ms(existing) > timestamp_ms(incoming)
            end

            existing_serial, existing_index = serial_and_index(existing)
            incoming_serial, incoming_index = serial_and_index(incoming)
            return existing_serial > incoming_serial if existing_serial != incoming_serial

            existing_index > incoming_index # RTP2b2
          end

          def serial_and_index(message)
            parts = safe_id(message).to_s.split(':')
            [parts[-2].to_i, parts[-1].to_i]
          end

          def timestamp_ms(message)
            value = message.attributes[:timestamp]
            return value.to_i if value.kind_of?(Numeric)

            time = message.timestamp
            time ? (time.to_f * 1000).round : 0
          rescue StandardError
            0
          end

          def safe_id(message)
            message.id
          rescue StandardError
            nil
          end
        end

        # The members of a channel, keyed by memberKey (RTP2). A pure data structure: the
        # caller emits what +put+, +remove+ and +end_sync+ return.
        #
        # @api private
        class MembersMap
          def initialize
            clear
          end

          # Applies an ENTER, UPDATE or PRESENT (RTP2d). Returns the message to emit, with
          # its original action, or nil if it was stale (RTP2a).
          def put(message)
            key = message.member_key
            existing = @members[key]
            @residual&.delete(key) # RTP19: seen in the sync, even if stale
            return nil if existing && Newness.existing_newer?(existing, message)

            @members[key] = stored(message, :present) # RTP2d2
            message
          end

          # Applies a LEAVE (RTP2h). Returns the LEAVE to emit, or nil: for an unknown or
          # stale member, or during a sync, when the member is kept as ABSENT (RTP2h2a).
          def remove(message)
            key = message.member_key
            existing = @members[key]
            return nil unless existing

            @residual&.delete(key)
            return nil if Newness.existing_newer?(existing, message)

            if @sync_in_progress
              @members[key] = stored(message, :absent)
              nil
            else
              @members.delete(key)
              message
            end
          end

          # The stored member, PRESENT or ABSENT, or nil.
          def get(member_key)
            @members[member_key]
          end

          # The PRESENT members.
          def values
            @members.values.select { |member| member.action == :present }
          end

          def clear
            @members = {}
            @sync_in_progress = false
            @residual = nil
          end

          # RTP19: members not seen by the end of the sync will leave. Starting a sync
          # while one is in progress discards it (RTP18a).
          def start_sync
            @sync_in_progress = true
            @residual = @members.keys
          end

          def sync_in_progress?
            @sync_in_progress
          end

          # Ends the sync (RTP18b): drops ABSENT members (RTP2h2b) and removes the members
          # the sync didn't mention (RTP19). Returns a synthesized LEAVE for each of the
          # latter, to emit.
          def end_sync
            return [] unless @sync_in_progress

            @members.delete_if { |_key, member| member.action == :absent }
            leaves = (@residual || []).map { |key| @members.delete(key) }.compact.map { |member| synthesized_leave(member) }
            @sync_in_progress = false
            @residual = nil
            leaves
          end

          # Removes every member and returns a synthesized LEAVE for each (RTP19a).
          def leave_all
            leaves = values.map { |member| synthesized_leave(member) }
            clear
            leaves
          end

          private

          def stored(message, action)
            message.shallow_clone(action: action)
          end

          # RTP19: the member's attributes, with action LEAVE, no id and the current time.
          def synthesized_leave(member)
            attributes = member.attributes.to_hash.merge(action: :leave, timestamp: (Time.now.to_f * 1000).round)
            attributes.delete(:id)
            Ably::Models::PresenceMessage.new(attributes)
          end
        end

        # This connection's own members, keyed by clientId (RTP17, RTP17h): those to
        # re-enter after a non-resumed attach.
        #
        # @api private
        class LocalMembersMap
          def initialize
            clear
          end

          # Applies an ENTER, UPDATE or PRESENT, with the RTP2a newness check.
          def put(message)
            existing = @members[message.client_id]
            return false if existing && Newness.existing_newer?(existing, message)

            @members[message.client_id] = message.shallow_clone(action: :present)
            true
          end

          # Applies a LEAVE, unless it was synthesized (RTP17b). True if applied.
          def remove(message)
            return false if Newness.synthesized?(message)

            !@members.delete(message.client_id).nil?
          end

          def get(client_id)
            @members[client_id]
          end

          def values
            @members.values
          end

          def clear
            @members = {}
          end
        end

        # @api private
        attr_reader :channel

        # @api private: the RTP2 map, for tests that inject members (RTP19).
        attr_reader :members

        # @api private
        def initialize(channel)
          @channel = channel
          @members = MembersMap.new
          @local_members = LocalMembersMap.new
          @listeners = Ably::PubSub::Realtime::Channel::MessageEmitter.new(channel, key: ->(message) { message.action.to_sym.to_s })
          @queue = []          # RTP16b: [protocol message, waiter], until ATTACHED
          @sync_waiters = []
          @sync_complete = false
          @sync_sequence = nil
          @own_data = {}
        end

        # True once the presence sync after the last attach completed (RTP13).
        def sync_complete?
          @sync_complete
        end

        # Enters this client (RTP8), blocking until the server acknowledges it.
        # @return [void]
        def enter(data = nil, extras: nil, timeout: nil)
          send_presence(:enter, nil, data, extras, timeout)
        end

        # Updates this client's data (RTP9), entering it if needed.
        # @return [void]
        def update(data = nil, extras: nil, timeout: nil)
          send_presence(:update, nil, data, extras, timeout)
        end

        # Leaves (RTP10). Without +data+, sends the data this client last entered or
        # updated with (RTP10a).
        # @return [void]
        def leave(data = NOT_GIVEN, extras: nil, timeout: nil)
          send_presence(:leave, nil, data, extras, timeout)
        end

        # Enters +client_id+ on this client's behalf (RTP14, RTP15).
        # @return [void]
        def enter_client(client_id, data = nil, extras: nil, timeout: nil)
          send_presence(:enter, client_id, data, extras, timeout)
        end

        # @return [void]
        def update_client(client_id, data = nil, extras: nil, timeout: nil)
          send_presence(:update, client_id, data, extras, timeout)
        end

        # @return [void]
        def leave_client(client_id, data = NOT_GIVEN, extras: nil, timeout: nil)
          send_presence(:leave, client_id, data, extras, timeout)
        end

        # The members present (RTP11): attaches the channel if needed (RTP11e) and, unless
        # +wait_for_sync+ is false, waits for the sync to complete (RTP11c1). Filters by
        # +client_id+ and +connection_id+ (RTP11c2, RTP11c3).
        # @return [Array<Ably::Models::PresenceMessage>]
        def get(wait_for_sync: true, client_id: nil, connection_id: nil, timeout: nil)
          if channel.raw_state == :suspended
            if wait_for_sync
              raise Ably::Exceptions::InvalidState.new(
                "Presence state is out of sync as channel '#{channel.name}' is SUSPENDED", 400, 91005
              ) # RTP11d
            end
          else
            ensure_active_channel(timeout) # RTP11e
            check_presence_subscribe_mode # RTP11f
          end

          waiter = Runtime::Waiter.new(client)
          client.io.post do
            if wait_for_sync && channel.raw_state != :suspended
              await_sync(waiter)
            else
              waiter.complete(@members.values)
            end
          end
          members = waiter.wait(timeout, 'presence get')
          members.select do |member|
            (client_id.nil? || member.client_id == client_id) && (connection_id.nil? || member.connection_id == connection_id)
          end
        end

        # Registers a listener for presence messages, optionally only those with one of
        # +actions+ (RTP6), then attaches the channel unless +attach_on_subscribe+ is
        # false (RTP6d). The listener stays registered if the attach fails.
        # @return [Ably::Subscription]
        def subscribe(*actions, timeout: nil, &block)
          raise ArgumentError, 'a block is required' unless block

          subscription = @listeners.add(actions.flatten.map { |action| action.to_sym.to_s }, block, nil)
          channel.attach_implicitly(timeout) if channel.options.attach_on_subscribe
          subscription
        end

        # Removes presence listeners (RTP7).
        def unsubscribe(*actions, &block)
          target = actions.last.kind_of?(Ably::Subscription) ? actions.pop : nil
          @listeners.remove(actions.flatten.map { |action| action.to_sym.to_s }, target || block)
          nil
        end

        # Presence history, from the REST API (RTP12).
        # @return [Ably::Models::PaginatedResult<Ably::Models::PresenceMessage>]
        def history(options = {})
          channel.rest_channel.presence.history(options)
        end

        # ---- IO thread -----------------------------------------------------------------

        # @api private: a PRESENCE ProtocolMessage (RTP2).
        def handle_presence(protocol_message)
          protocol_message.presence.each do |message|
            decode(message)
            apply(message)
          end
        end

        # @api private: a SYNC ProtocolMessage (RTP18).
        def handle_sync(protocol_message)
          return unless %i[attached attaching].include?(channel.raw_state)

          serial = protocol_message.attributes[:channel_serial]
          sequence, cursor = serial ? serial.to_s.split(':', 2) : [nil, nil]
          # RTP18a: a new sequence starts a sync, discarding any in flight.
          if !@members.sync_in_progress? || (@sync_sequence && sequence != @sync_sequence)
            @members.start_sync
          end
          @sync_sequence = sequence

          protocol_message.presence.each do |message|
            decode(message)
            apply(message)
          end

          end_sync if serial.nil? || cursor.to_s.empty? # RTP18b, RTP18c
        end

        # @api private: the channel became ATTACHED, or had a non-resumed ATTACHED while
        # attached.
        def channel_attached(has_presence, _resumed)
          if has_presence
            # RTP1: a SYNC follows; it starts when the first SYNC message arrives (RTP18a).
            @sync_complete = false
          else
            # RTP1, RTP19a
            @members.end_sync if @members.sync_in_progress?
            @members.leave_all.each { |leave| emit(leave) }
            complete_sync
          end
          send_queued # RTP5b
          reenter # RTP17i
        end

        # @api private: RTP5.
        def channel_state_changed(state, reason)
          case state
          when :detached, :failed
            fail_queued(state_error(state, reason)) # RTP5a
            @members.clear
            @local_members.clear
            @sync_complete = false
            fail_sync_waiters(state_error(state, reason))
          when :suspended
            fail_queued(state_error(state, reason)) # RTP5f
            fail_sync_waiters(
              Ably::Exceptions::InvalidState.new(
                "Presence state is out of sync as channel '#{channel.name}' is SUSPENDED", 400, 91005
              )
            )
          end
        end

        # @api private: on the IO thread.
        def submit(protocol_message, waiter)
          case channel.raw_state
          when :attached
            channel.submit_message(protocol_message, waiter) # RTP16a
          when :initialized, :attaching
            unless client.options[:queue_messages]
              waiter.fail state_error(channel.raw_state, nil)
              return
            end
            @queue << [protocol_message, waiter] # RTP16b
            channel.request_attach(nil) if channel.raw_state == :initialized # RTP8d
          else
            waiter.fail state_error(channel.raw_state, channel.error_reason) # RTP8g, RTP16c
          end
        end

        private

        def client
          channel.client
        end

        def send_presence(action, client_id, data, extras, timeout)
          check_client_id!(client_id)
          effective_client_id = client_id || client.auth.client_id
          if data.equal?(NOT_GIVEN)
            data = @own_data[effective_client_id]
          elsif action != :leave
            @own_data[effective_client_id] = data
          end

          attributes = { action: action, data: data }
          attributes[:client_id] = client_id if client_id # RTP8c
          attributes[:extras] = extras if extras
          message = Ably::Models::PresenceMessage.new(attributes)
          message.encode(client.encoders, channel.options) # RTP8e
          protocol_message = { action: :presence, channel: channel.name_for_wire, presence: [message.as_json] }

          waiter = Runtime::Waiter.new(client)
          client.io.post { submit(protocol_message, waiter) }
          waiter.wait(timeout, "presence #{action}")
          nil
        end

        # RTP8j, RTP15f
        def check_client_id!(client_id)
          own = client.auth.client_id
          if client_id.nil?
            if own == '*' || (own.nil? && client.connection.manager.state == :connected)
              raise Ably::Exceptions::IncompatibleClientId.new(
                'Unable to enter presence channel without a client_id: use enter_client, or a client with a client_id', 400, 91000
              )
            end
          elsif own && own != '*' && own != client_id
            raise Ably::Exceptions::IncompatibleClientId.new(
              "Unable to enter presence as client_id '#{client_id}': the client's client_id is '#{own}'", 400, 40012
            )
          end
        end

        # RTL33
        def ensure_active_channel(timeout)
          case channel.raw_state
          when :attached, :suspended
            nil
          when :failed
            raise Ably::Exceptions::InvalidState.new(
              "Channel operation failed as channel '#{channel.name}' is FAILED", 400, 90001
            )
          else
            channel.attach(timeout: timeout)
          end
        end

        # RTP11f
        def check_presence_subscribe_mode
          return unless channel.raw_state == :attached

          modes = channel.modes
          return if modes.nil? || modes.empty? || modes.include?(:presence_subscribe)

          message = "Channel '#{channel.name}' is attached without the presence_subscribe mode, so its members have not been delivered to this client"
          if client.options[:strict_mode]
            raise Ably::Exceptions::InvalidRequest.new(message, 400, 91008) # RTP11f1
          end

          client.logger.warn { message } # RTP11f2
        end

        def decode(message)
          message.decode(client.encoders, channel.options)
        rescue Ably::Exceptions::CipherError, Ably::Exceptions::EncoderError => e
          client.logger.error { "Channel '#{channel.name}': could not decode presence message: #{e.message}" }
        end

        def apply(message)
          apply_local(message)
          emitted = case message.action.to_sym
                    when :enter, :update, :present then @members.put(message)
                    when :leave then @members.remove(message)
                    end
          emit(emitted) if emitted
        end

        # RTP17b
        def apply_local(message)
          return unless message.connection_id && message.connection_id == client.connection.id

          case message.action.to_sym
          when :enter, :update, :present then @local_members.put(message)
          when :leave then @local_members.remove(message)
          end
        end

        def emit(message)
          @listeners.emit(message)
        end

        def end_sync
          @members.end_sync.each { |leave| emit(leave) }
          @sync_sequence = nil
          complete_sync
        end

        def complete_sync
          @sync_complete = true
          waiters = @sync_waiters
          @sync_waiters = []
          waiters.each { |waiter| waiter.complete(@members.values) }
        end

        def await_sync(waiter)
          if @sync_complete && !@members.sync_in_progress?
            waiter.complete(@members.values)
          else
            @sync_waiters << waiter
          end
        end

        def fail_sync_waiters(error)
          waiters = @sync_waiters
          @sync_waiters = []
          waiters.each { |waiter| waiter.fail(error) }
        end

        def send_queued
          queued = @queue
          @queue = []
          queued.each { |protocol_message, waiter| channel.submit_message(protocol_message, waiter) }
        end

        def fail_queued(error)
          queued = @queue
          @queue = []
          queued.each { |_protocol_message, waiter| waiter.fail(error) }
        end

        # RTP17g: ENTER each of this connection's members again.
        def reenter
          @local_members.values.each do |member|
            attributes = { action: :enter, client_id: member.client_id, data: member.data }
            attributes[:encoding] = member.encoding if member.encoding
            attributes[:extras] = member.extras if member.attributes[:extras]
            attributes[:id] = member.id if member.connection_id == client.connection.id # RTP17g1
            message = Ably::Models::PresenceMessage.new(attributes)
            message.encode(client.encoders, channel.options)
            protocol_message = { action: :presence, channel: channel.name_for_wire, presence: [message.as_json] }

            waiter = Runtime::Waiter.new(client)
            waiter.on_complete do |outcome, error|
              next if outcome == :ok

              reason = Ably::Models::ErrorInfo.new(
                code: 91004,
                status_code: 400,
                message: "Unable to automatically re-enter presence channel for client_id '#{member.client_id}'",
                cause: error_info(error)
              )
              client.logger.warn { reason.message }
              client.io.post { channel.emit_update(reason, resumed: true) } # RTP17e
            end
            channel.submit_message(protocol_message, waiter)
          end
        end

        def error_info(error)
          return error if error.kind_of?(Ably::Models::ErrorInfo)
          return nil unless error

          Ably::Models::ErrorInfo.new(
            code: error.respond_to?(:code) ? error.code : nil,
            status_code: error.respond_to?(:status) ? error.status : nil,
            message: error.message
          )
        end

        def state_error(state, reason)
          Ably::Exceptions::InvalidState.new(
            "Unable to perform presence operation: channel '#{channel.name}' is #{state}#{reason ? " (#{reason.message})" : ''}",
            400,
            91001
          )
        end
      end
    end
  end
end
