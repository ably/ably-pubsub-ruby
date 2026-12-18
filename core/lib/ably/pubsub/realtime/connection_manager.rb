require 'json'
require 'msgpack'
require 'securerandom'

module Ably
  module PubSub
    module Realtime
      # The connection's state machine. Every method runs on the IO thread, except the
      # readers and the few methods documented otherwise.
      #
      # @api private
      class ConnectionManager
        include Ably::Modules::Conversions

        TOKEN_ERROR_CODES = (40140...40150).freeze

        # Codes for errors the client raises itself.
        module Codes
          CONNECTION_FAILED = 80000
          CONNECTION_SUSPENDED = 80002
          DISCONNECTED = 80003
          CONNECTION_TIMED_OUT = 80014
          CONNECTION_CLOSED = 80017
          TOKEN_REQUEST_FAILED = 80019
          TIMEOUT = 50003
          TOKEN_NOT_RENEWABLE = 40171
          BASIC_AUTH_WITHOUT_TLS = 40103
          INVALID_STATE = 90001
          BAD_REQUEST = 40000
        end

        # One message waiting to be sent, or sent and waiting for its ACK.
        PendingMessage = Struct.new(:message, :waiter, :msg_serial, :sent)

        # One try at opening a transport to one host.
        class Attempt
          attr_reader :host, :generation
          # +dialed+: the transport factory was asked to connect, so the attempt is past
          # authentication. +handle+ is what it returned, if anything, for aborting.
          attr_accessor :transport, :handle, :resume_key, :recover_key, :opened, :connected, :dialed

          def initialize(generation, host)
            @generation = generation
            @host = host
          end
        end

        attr_reader :state, :error_reason, :id, :key, :details, :msg_serial

        def initialize(connection, client)
          @connection = connection
          @client = client
          @state = :initialized
          @error_reason = nil
          @id = nil
          @key = nil
          @details = nil
          @msg_serial = 0
          @queued = []
          @pending = []
          @connect_waiters = []
          @close_waiters = []
          @pings = {}
          @deferred_pings = []
          @timers = {}
          @generation = 0
          @attempt = nil
          @retry_count = 0
          @ttl_deadline = nil
          @fallback_hosts = []
          @token_renewed_in_cycle = false
          @auth_generation = 0
          @reauth_waiters = []
          @recovery_context = nil
        end

        # RTN21: connectionStateTtl and maxIdleInterval come from the last CONNECTED message,
        # in milliseconds as sent.
        def connection_state_ttl_ms
          ms = @raw_details && @raw_details[:connection_state_ttl]
          ms ? ms.to_f : 120_000.0
        end

        def max_idle_interval_ms
          ms = @raw_details && @raw_details[:max_idle_interval]
          ms ? ms.to_f : nil
        end

        # ---- Requests from callers ------------------------------------------------------

        def request_connect(waiter)
          @connect_waiters << waiter if waiter
          case state
          when :connected
            complete_connect_waiters
          when :connecting
            nil
          when :closing
            # RTN11b: a new connection; the old one's CLOSED must not affect it.
            abandon_transport
            client.channels.connection_closed(nil)
            reset_connection_data
            client.channels.reinitialize
            start_connecting
          when :closed, :failed
            reset_connection_data # RTN11d
            client.channels.reinitialize
            start_connecting
          when :disconnected, :suspended
            start_connecting # RTN11c
          else
            start_connecting
          end
        end

        def request_close(waiter)
          @close_waiters << waiter if waiter
          case state
          when :closed, :failed
            complete_close_waiters
          when :closing
            nil
          when :connected
            send_close_message
          when :connecting
            # RTN12f: CLOSING now; CLOSE goes once CONNECTED arrives, else CLOSED.
            if @attempt && @attempt.transport && @attempt.connected
              send_close_message
            elsif @attempt && @attempt.transport
              transition(:closing)
              start_close_timer
            else
              abandon_transport
              transition_to_closed
            end
          else
            # RTN12d, and INITIALIZED.
            abandon_transport
            transition_to_closed
          end
        end

        def request_ping(waiter)
          case state
          when :connected
            send_ping(waiter)
          when :connecting, :disconnected
            @deferred_pings << waiter # RTN13d
          else
            waiter.fail invalid_state_error("Cannot ping: the connection is #{state}") # RTN13b
          end
        end

        # RTC8: an explicit authorize() has obtained +token+; apply it to the connection.
        def reauthorize(waiter)
          case state
          when :connected
            # RTC8a: send the token authorize() just obtained.
            @reauth_waiters << waiter
            token = client.auth.current_token_details
            if token
              write(action: :auth, auth: { accessToken: token.token })
            else
              send_auth_message
            end
          when :connecting
            # RTC8b: halt this attempt and connect again with the new token.
            @connect_waiters << ReauthWaiter.new(waiter)
            abandon_transport
            start_connecting(continue_cycle: true)
          when :closing
            @connect_waiters << ReauthWaiter.new(waiter)
            request_connect(nil)
          else
            # RTC8c (and INITIALIZED, which RTC8c doesn't list).
            @connect_waiters << ReauthWaiter.new(waiter)
            request_connect(nil)
          end
        end

        # Completes the waiter given to authorize() with the outcome of the connection.
        class ReauthWaiter
          def initialize(waiter)
            @waiter = waiter
          end

          def complete(_value = nil)
            @waiter.complete
          end

          def fail(error)
            @waiter.fail(error)
          end
        end

        # Sends +message+ (a Hash for ProtocolMessage) once possible. Messages that expect an
        # ACK complete +waiter+ with the ACK's result; others complete it when sent.
        def send_message(message, waiter)
          case state
          when :connected
            send_now(PendingMessage.new(message, waiter, nil, false))
          when :initialized, :connecting, :disconnected
            if client.queue_messages
              @queued << PendingMessage.new(message, waiter, nil, false) # RTL6c2
            else
              waiter&.fail Ably::Exceptions::MessageQueueingDisabled.new(
                "Message cannot be published: the connection is #{state} and queue_messages is false", 400, 80000
              )
            end
          else
            waiter&.fail state_error # RTL6c4
          end
        end

        # Sends a message that doesn't wait for an ACK (ATTACH, DETACH, AUTH...), if connected.
        def send_protocol_message(message)
          return false unless state == :connected && @attempt && @attempt.transport

          write(message)
          true
        end

        def connected?
          state == :connected
        end

        # Fails every queued or pending message on +channel_name+ with +error+ (RTL11 for
        # presence, RTL6c4).
        def fail_queued_messages_for_channel(channel_name, error, actions = nil)
          [@queued, @pending].each do |list|
            list.reject! do |pending|
              next false unless pending.message[:channel] == channel_name
              next false if actions && !actions.include?(pending.message[:action])
              next false if list.equal?(@pending) && pending.sent

              pending.waiter&.fail error
              true
            end
          end
        end

        def create_recovery_key
          return nil if key.nil? || %i[closing closed failed].include?(state)

          RecoveryKeyContext.new(key, msg_serial, client.channels.channel_serials).to_json
        end

        # RTN16f, RTN16j: state from the recover option. Called while constructing.
        def recover_from(context)
          @recovery_context = context
          @msg_serial = context.msg_serial.to_i
        end

        # REC3, RTN17j: GET the connectivity check URL and look for "yes". Runs on the
        # calling thread.
        def check_connectivity
          url = client.options[:connectivity_check_url] || "https:#{Ably::INTERNET_CHECK.fetch(:url)}"
          uri = URI(url)
          adapter = client.rest_client.custom_http_adapter
          connection = Faraday.new("#{uri.scheme}://#{uri.host}#{uri.port && ![80, 443].include?(uri.port) ? ":#{uri.port}" : ''}") do |faraday|
            faraday.options.open_timeout = client.rest_client.http_defaults.fetch(:open_timeout)
            faraday.options.timeout = client.rest_client.http_defaults.fetch(:request_timeout)
            if adapter
              faraday.adapter(*adapter)
            else
              faraday.adapter :typhoeus
            end
          end
          response = connection.get(uri.request_uri)
          response.status == 200 && response.body.to_s.include?('yes')
        rescue StandardError => e
          logger.debug { "Connection: connectivity check failed: #{e.class}: #{e.message}" }
          false
        end

        def reset_after_fork
          @attempt = nil
          @timers = {}
          @pings = {}
          @deferred_pings = []
          @queued = []
          @pending = []
          @connect_waiters = []
          @close_waiters = []
          @reauth_waiters = []
          was = state
          @key = nil
          @id = nil
          @state = :initialized
          return unless %i[connected connecting disconnected].include?(was) && client.options[:reconnect_after_fork]

          client.channels.prepare_after_fork
          client.io.post { request_connect(nil) }
        end

        # ---- Transport events (posted to the IO thread by TransportListener) -------------

        def transport_opened(attempt, transport)
          return transport.close if stale?(attempt)

          attempt.transport = transport
          attempt.opened = true
          logger.debug { "Connection: transport open to #{attempt.host}" }
        end

        def transport_frame(attempt, data, binary)
          return if stale?(attempt)

          message = decode(data, binary)
          return unless message

          activity_received
          handle_protocol_message(message)
        end

        def transport_ping(attempt)
          return if stale?(attempt)

          activity_received
        end

        def transport_closed(attempt, code, reason)
          return if stale?(attempt)

          logger.debug { "Connection: transport closed (#{code} #{reason})" }
          attempt.transport = nil
          case state
          when :closing
            transition_to_closed # RTN12c
          when :connected
            connection_lost(disconnected_error("Connection to Ably was lost (#{code})")) # RTN15a
          when :connecting
            attempt_failed(disconnected_error("Connection to Ably closed before it was established (#{code})"),
                           fallback: !attempt.connected)
          end
        end

        def transport_failed(attempt, error)
          return if stale?(attempt)

          logger.debug { "Connection: transport failed: #{error.class}: #{error.message}" }
          attempt.transport = nil
          reason = Ably::Models::ErrorInfo.new(
            code: Codes::DISCONNECTED, status_code: 503, message: "Unable to connect to #{attempt.host}: #{error.message}"
          )
          case state
          when :closing
            transition_to_closed
          when :connecting
            attempt_failed(reason, fallback: true)
          when :connected
            connection_lost(reason)
          end
        end

        # ---- Protocol messages -----------------------------------------------------------

        def handle_protocol_message(message)
          action = protocol_action(message)
          case action
          when :heartbeat then handle_heartbeat(message)
          when :connected then handle_connected(message)
          when :disconnected then handle_disconnected(message)
          when :error then message.channel ? client.channels.handle_protocol_message(message) : handle_error(message)
          when :closed then handle_closed(message)
          when :ack then handle_ack(message)
          when :nack then handle_nack(message)
          when :auth then handle_server_auth_request
          when :ping then handle_ping_request(message)
          when :attached, :detached, :message, :presence, :sync, :annotation, :object, :object_sync
            client.channels.handle_protocol_message(message)
          else
            logger.debug { "Connection: ignoring a ProtocolMessage with action #{message.attributes[:action].inspect}" }
          end
        end

        def protocol_action(message)
          message.action.to_sym
        rescue KeyError, StandardError
          nil
        end

        def handle_heartbeat(message)
          ping_id = message.attributes[:id]
          return unless ping_id && @pings.key?(ping_id)

          ping = @pings.delete(ping_id)
          ping[:timer]&.cancel
          elapsed_ms = client.clock.monotonic_ms - ping[:started]
          ping[:waiter].complete(elapsed_ms / 1000.0)
        end

        def handle_ping_request(message)
          pong = { action: Ably::Models::ProtocolMessage::ACTION.Pong.to_i }
          pong[:id] = message.attributes[:id] if message.attributes[:id]
          write(pong)
        rescue NameError
          nil
        end

        def handle_connected(message)
          attempt = @attempt
          cancel_timer(:attempt)
          attempt.connected = true if attempt
          resuming_id = @id
          new_id = message.connection_id
          details = message.connection_details
          @details = details
          @raw_details = message.attributes[:connection_details] || {}
          @key = details.connection_key || message.attributes[:connection_key] || @key # RTN15e
          @id = new_id
          @retry_count = 0
          @ttl_deadline = nil
          @token_renewed_in_cycle = false
          error = message.error

          if details.client_id
            begin
              client.auth.configure_client_id(details.client_id)
            rescue Ably::Exceptions::IncompatibleClientId => e
              logger.error { "Connection: #{e.message}" }
            end
          end

          if state == :closing
            # RTN12f: closing was requested while connecting.
            send_close_message
            return
          end

          if state == :connected
            # RTN24
            @error_reason = error if error
            emit(:connected, :connected, error, event: :update)
            complete_reauth_waiters(nil)
            restart_idle_timer
            return
          end

          resumed = resuming_id && resuming_id == new_id && error.nil?
          recovering = !@recovery_context.nil?
          recovered = recovering && error.nil? # RTN16f: keep the recovered msgSerial
          if !resumed && !recovered && (resuming_id || recovering)
            # RTN15c7, RTN16l: a new connection; msgSerial restarts from 0 (RTN19a2).
            @msg_serial = 0
            @pending.each { |pending| pending.msg_serial = nil }
          end
          @recovery_context = nil
          client.disable_automatic_connection_recovery # RTN16k

          # RTN25: the error from a failed resume or recovery (RTN15c7, RTN16e), or none. A
          # clean CONNECTED clears the reason for the outage it ends, as ably-js does.
          @error_reason = error
          # RTL3d1: the channels' transitions come before CONNECTED reaches listeners.
          @state = :connected
          client.channels.connection_connected(resumed)
          @state = :connecting
          transition(:connected, reason: error)
          restart_idle_timer

          # RTN19a: resend what awaits an ACK, then what was queued (RTL6c2).
          resend = @pending
          @pending = []
          (resend + @queued.tap { @queued = [] }).each { |pending| send_now(pending) }

          complete_connect_waiters
          complete_reauth_waiters(nil)
          @deferred_pings.each { |waiter| send_ping(waiter) }
          @deferred_pings = []
        end

        def handle_disconnected(message)
          error = message.error || disconnected_error('Ably sent DISCONNECTED')
          if token_error?(error)
            handle_token_error(error, during: state)
            return
          end

          case state
          when :connecting
            fallback = error.status_code.to_i.between?(500, 504) # RTN17f1
            abandon_transport
            attempt_failed(error, fallback: fallback)
          when :connected
            abandon_transport
            connection_lost(error) # RTN15h3
          when :closing
            abandon_transport
            transition_to_closed
          end
        end

        def handle_error(message)
          error = message.error || Ably::Models::ErrorInfo.new(code: Codes::CONNECTION_FAILED, message: 'Ably sent ERROR')
          if token_error?(error) && %i[connecting connected].include?(state)
            # RTN14b, RTN15c5: a token error while connecting or resuming.
            if state == :connected && @reauth_waiters.any?
              # RTC8a2: the AUTH failed.
              fail_connection(error)
              return
            end
            handle_token_error(error, during: state)
            return
          end

          if state == :closing
            abandon_transport
            transition_to_closed
            return
          end
          fail_connection(error) # RTN14a, RTN14g, RTN15j, RTN15c4
        end

        def handle_closed(_message)
          abandon_transport
          transition_to_closed
        end

        def handle_ack(message)
          serial = message.attributes[:msg_serial].to_i
          count = [message.attributes[:count].to_i, 1].max
          # TR4s: one PublishResult per acknowledged ProtocolMessage. A lone object is
          # taken as the first's.
          res = message.attributes[:res]
          results = res.kind_of?(Array) ? res : [res]
          acked = @pending.select { |pending| pending.msg_serial && pending.msg_serial >= serial && pending.msg_serial < serial + count }
          acked.each do |pending|
            @pending.delete(pending)
            result = results[pending.msg_serial - serial]
            pending.waiter&.complete(result)
          end
        end

        def handle_nack(message)
          serial = message.attributes[:msg_serial].to_i
          count = [message.attributes[:count].to_i, 1].max
          error = message.error || Ably::Models::ErrorInfo.new(code: 50000, status_code: 500, message: 'Message was NACKed')
          nacked = @pending.select { |pending| pending.msg_serial && pending.msg_serial >= serial && pending.msg_serial < serial + count }
          nacked.each do |pending|
            @pending.delete(pending)
            pending.waiter&.fail delivery_failed(error)
          end
        end

        # RTN22: the server asked the client to re-authenticate.
        def handle_server_auth_request
          send_auth_message
        end

        # ---- Connecting ------------------------------------------------------------------

        def start_connecting(continue_cycle: false, host: nil)
          cancel_timer(:retry)
          @ttl_deadline ||= client.clock.monotonic_ms + connection_state_ttl_ms
          @fallback_hosts = shuffled_fallback_hosts unless continue_cycle || host
          attempt = new_attempt(host || client.primary_domain)
          transition(:connecting) unless state == :connecting
          schedule(:attempt, client.options.fetch(:realtime_request_timeout)) { attempt_timed_out(attempt) }
          obtain_auth_params(attempt, force: false)
        end

        def new_attempt(host)
          abandon_transport
          @generation += 1
          @attempt = Attempt.new(@generation, host)
        end

        def obtain_auth_params(attempt, force:)
          auth = client.auth
          # A forced renewal follows a token error (RTN14b, RTN15h2): even a client using
          # basic auth gets a token then, as its key can request one.
          unless auth.using_token_auth? || force
            # RSA1, RSC18: the key goes in the connection URL, so never over a connection
            # without TLS.
            unless auth.authentication_security_requirements_met?
              fail_connection(Ably::Models::ErrorInfo.new(
                code: Codes::BASIC_AUTH_WITHOUT_TLS, status_code: 401, message: 'Cannot use Basic Auth over non-TLS connections'
              ))
              return
            end

            open_transport(attempt, 'key' => auth.key)
            return
          end

          token = auth.current_token_details
          if !force && token && !token_expired?(token)
            open_transport(attempt, 'accessToken' => token.token)
            return
          end

          unless auth.token_renewable?
            if token
              open_transport(attempt, 'accessToken' => token.token)
            else
              fail_connection(Ably::Models::ErrorInfo.new(
                code: Codes::TOKEN_NOT_RENEWABLE, status_code: 401, message: 'No valid token and no means to renew it'
              ))
            end
            return
          end

          request_token(attempt) do |outcome, value|
            next if stale?(attempt)

            if outcome == :ok
              open_transport(attempt, 'accessToken' => value.token)
            else
              auth_failed(value)
            end
          end
        end

        # Requests a token on a helper thread and calls the block with [:ok, token] or
        # [:error, ErrorInfo] on the IO thread.
        def request_token(_attempt = nil, &block)
          generation = (@auth_generation += 1)
          client.run_helper('ably-auth') do
            outcome = begin
              [:ok, client.auth.renew_token]
            rescue StandardError => e
              [:error, e]
            end
            client.io.post do
              next unless generation == @auth_generation

              if outcome.first == :error
                block.call(:error, auth_error(outcome.last))
              else
                block.call(*outcome)
              end
            end
          end
        end

        # RSA4c, RSA4d: turns a failed token request into the 80019 the connection reports.
        def auth_error(error)
          cause = error_info_from(error)
          status = cause.status_code.to_i == 403 ? 403 : 401
          Ably::Models::ErrorInfo.new(
            code: Codes::TOKEN_REQUEST_FAILED, status_code: status,
            message: "Unable to obtain a token: #{cause.message}", cause: cause
          )
        end

        def error_info_from(error)
          return error if error.kind_of?(Ably::Models::ErrorInfo)

          base = error.instance_variable_get(:@base_exception) if error.kind_of?(Ably::Exceptions::BaseAblyException)
          return error_info_from(base) if base && (base.respond_to?(:code) || base.kind_of?(Ably::Models::ErrorInfo))

          Ably::Models::ErrorInfo.new(
            code: error.respond_to?(:code) ? error.code : nil,
            status_code: error.respond_to?(:status) ? error.status : nil,
            message: error.message
          )
        end

        # An authentication attempt failed while connecting (RSA4c2) or connected (RSA4c3).
        def auth_failed(error)
          if error.status_code.to_i == 403
            abandon_transport
            fail_connection(error) # RSA4d
            return
          end

          case state
          when :connecting
            abandon_transport
            attempt_failed(error, fallback: false)
          when :connected
            @error_reason = error # RSA4c1, RSA4c3
            complete_reauth_waiters(error)
          end
        end

        def open_transport(attempt, auth_params)
          return if stale?(attempt)

          url = connection_url(attempt, auth_params)
          logger.debug { "Connection: opening #{url.to_s.sub(/(key|accessToken)=[^&]+/, '\1=[REDACTED]')}" }
          listener = TransportListener.new(self, attempt, client)
          attempt.dialed = true
          attempt.handle = client.transport_factory.connect(url.to_s, listener)
        rescue StandardError => e
          transport_failed(attempt, e)
        end

        def connection_url(attempt, auth_params)
          params = {
            'format' => client.protocol.to_s,
            'v' => Ably::PROTOCOL_VERSION,
            'agent' => client.rest_client.agent,
            'heartbeats' => client.options.fetch(:websocket_heartbeats_disabled) ? 'true' : 'false',
            'echo' => client.echo_messages ? 'true' : 'false'
          }
          client_id = client.auth.client_id_for_request
          params['clientId'] = client_id if client_id
          params.merge!(auth_params)
          if key
            params['resume'] = key # RTN15b
            attempt.resume_key = key
          elsif @recovery_context
            params['recover'] = @recovery_context.connection_key # RTN16k
            attempt.recover_key = @recovery_context.connection_key
          end
          params.merge!(client.transport_params)
          uri = client.uri_for_host(attempt.host)
          uri.path = '/'
          uri.query = URI.encode_www_form(params)
          uri
        end

        def attempt_timed_out(attempt)
          return if stale?(attempt) || attempt.connected

          if attempt.dialed
            abandon_transport
            error = Ably::Models::ErrorInfo.new(
              code: Codes::CONNECTION_TIMED_OUT, status_code: 503, message: 'Connection timeout: no CONNECTED from Ably within realtime_request_timeout'
            )
            if state == :closing
              transition_to_closed
            else
              attempt_failed(error, fallback: true) # RTN14c
            end
          else
            # Still waiting for a token (RSA4c2).
            @auth_generation += 1
            error = Ably::Models::ErrorInfo.new(
              code: Codes::TOKEN_REQUEST_FAILED, status_code: 401, message: 'Timed out waiting for a token',
              cause: Ably::Models::ErrorInfo.new(code: Codes::TIMEOUT, status_code: 500, message: 'Token request timeout')
            )
            if state == :closing
              transition_to_closed
            else
              attempt_failed(error, fallback: false)
            end
          end
        end

        # A connection attempt failed (RTN14d, RTN14e), possibly in a way that warrants a
        # fallback host (RTN17f).
        def attempt_failed(error, fallback:)
          cancel_timer(:attempt)
          if state == :closing
            transition_to_closed
            return
          end

          if fallback && !@fallback_hosts.empty?
            try_fallback(error)
            return
          end
          disconnect_and_retry(error)
        end

        # RTN17j: check the internet is up, then try the next fallback host.
        def try_fallback(error)
          attempt = @attempt
          client.run_helper('ably-connectivity') do
            up = check_connectivity
            client.io.post do
              next unless attempt.equal?(@attempt) && state == :connecting

              if up && !@fallback_hosts.empty?
                start_connecting(continue_cycle: true, host: @fallback_hosts.shift)
              else
                disconnect_and_retry(error)
              end
            end
          end
        end

        def disconnect_and_retry(error)
          abandon_transport
          @error_reason = error
          if ttl_exceeded?
            suspend(error)
            return
          end

          @retry_count += 1
          delay = Backoff.retry_delay(client.options.fetch(:disconnected_retry_timeout), @retry_count)
          transition(:disconnected, reason: error, retry_in: delay)
          fail_unqueueable_messages(error) unless client.queue_messages # RTN7d
          schedule(:retry, delay) { start_connecting if state == :disconnected }
          schedule_suspend_check
        end

        def schedule_suspend_check
          return if @timers[:ttl]

          remaining = (@ttl_deadline || client.clock.monotonic_ms) - client.clock.monotonic_ms
          schedule(:ttl, [remaining, 0].max / 1000.0) do
            @timers.delete(:ttl)
            suspend(@error_reason) if state == :disconnected
          end
        end

        def ttl_exceeded?
          @ttl_deadline && client.clock.monotonic_ms >= @ttl_deadline
        end

        # RTN14e: SUSPENDED, retrying every suspendedRetryTimeout (RTN14f).
        def suspend(error)
          cancel_timer(:retry)
          cancel_timer(:ttl)
          abandon_transport
          error = suspended_error(error)
          @error_reason = error
          delay = client.options.fetch(:suspended_retry_timeout)
          transition(:suspended, reason: error, retry_in: delay)
          schedule(:retry, delay) { start_connecting(continue_cycle: false) if state == :suspended }
        end

        # The CONNECTED connection dropped (RTN15a, RTN15h3): pass through DISCONNECTED and
        # reconnect at once, resuming.
        def connection_lost(error)
          abandon_transport
          cancel_timer(:idle)
          @error_reason = error
          @ttl_deadline = client.clock.monotonic_ms + connection_state_ttl_ms
          @retry_count = 0
          transition(:disconnected, reason: error, retry_in: 0)
          fail_unqueueable_messages(error) unless client.queue_messages # RTN7d
          start_connecting
        end

        def handle_token_error(error, during:)
          abandon_transport
          unless client.auth.token_renewable?
            # RSA4a2, RTN15h1
            failure = Ably::Models::ErrorInfo.new(
              code: Codes::TOKEN_NOT_RENEWABLE, status_code: 401,
              message: "#{error.message} (the token can't be renewed: no key, authCallback or authUrl)", cause: error
            )
            fail_connection(failure)
            return
          end

          if during == :connecting && @token_renewed_in_cycle
            # RTN14b: the renewed token failed too.
            attempt_failed(error, fallback: false)
            return
          end

          @token_renewed_in_cycle = true
          client.auth.discard_token
          if state == :connected
            # RTN15h2: reconnect at once with a new token, resuming, passing through
            # DISCONNECTED on the way (RTN15h2i) as a transport drop does.
            cancel_timer(:idle)
            @ttl_deadline = client.clock.monotonic_ms + connection_state_ttl_ms
            @error_reason = error
            transition(:disconnected, reason: error, retry_in: 0)
          end
          attempt = new_attempt(client.primary_domain)
          transition(:connecting, reason: error) unless state == :connecting
          schedule(:attempt, client.options.fetch(:realtime_request_timeout)) { attempt_timed_out(attempt) }
          obtain_auth_params(attempt, force: true)
        end

        # RTN14a, RTN14g, RTN15j, RSA4d: FAILED.
        def fail_connection(error)
          cancel_all_timers
          abandon_transport
          @error_reason = error
          transition(:failed, reason: error)
          @id = nil # RTN8d
          @key = nil # RTN9d
          fail_all_messages(error)
          client.channels.connection_failed(error)
          fail_connect_waiters(connection_failed_error(error))
          complete_reauth_waiters(error)
          fail_pings(error)
          complete_close_waiters
        end

        # ---- Closing ---------------------------------------------------------------------

        def send_close_message
          cancel_timer(:idle)
          write(action: :close)
          transition(:closing)
          start_close_timer
        end

        def start_close_timer
          schedule(:close, client.options.fetch(:realtime_request_timeout)) do
            next unless state == :closing

            abandon_transport # RTN12b
            transition_to_closed
          end
        end

        def transition_to_closed
          cancel_all_timers
          abandon_transport
          return complete_close_waiters if state == :closed

          transition(:closed)
          @id = nil
          @key = nil
          error = closed_error
          fail_all_messages(error)
          client.channels.connection_closed(error)
          fail_connect_waiters(error)
          complete_reauth_waiters(error)
          fail_pings(error)
          complete_close_waiters
        end

        # ---- Reauthentication (RTC8, RTN22) ----------------------------------------------

        def send_auth_message
          generation = @generation
          request_token do |outcome, value|
            next unless generation == @generation

            if outcome == :ok
              if state == :connected
                write(action: :auth, auth: { accessToken: value.token })
              else
                # Not connected any more: the next attempt uses the new token.
                nil
              end
            else
              auth_failed(value)
            end
          end
        end

        # ---- Sending ---------------------------------------------------------------------

        def send_now(pending)
          message = pending.message
          if ack_required?(message)
            if pending.msg_serial.nil?
              pending.msg_serial = @msg_serial
              @msg_serial += 1
            end
            message = message.merge(msg_serial: pending.msg_serial)
            pending.sent = true
            @pending << pending
            write(message)
          else
            write(message)
            pending.waiter&.complete
          end
        end

        def ack_required?(message)
          %w[message presence annotation object].include?(action_name(message[:action]))
        end

        def action_name(action)
          action.kind_of?(Integer) ? Ably::Models::ProtocolMessage::ACTION(action).to_sym.to_s : action.to_s
        rescue StandardError
          action.to_s
        end

        def write(message)
          transport = @attempt && @attempt.transport
          return false unless transport

          protocol_message = message.kind_of?(Ably::Models::ProtocolMessage) ? message : Ably::Models::ProtocolMessage.new(message, logger: logger)
          if client.protocol_binary?
            transport.send_frame(protocol_message.to_msgpack, binary: true)
          else
            transport.send_frame(protocol_message.to_json, binary: false)
          end
          true
        rescue StandardError => e
          logger.error { "Connection: failed to send a ProtocolMessage: #{e.class}: #{e.message}" }
          false
        end

        def decode(data, binary)
          hash = binary ? MessagePack.unpack(data) : JSON.parse(data)
          Ably::Models::ProtocolMessage.new(hash, logger: logger)
        rescue StandardError => e
          logger.error { "Connection: dropping an undecodable frame: #{e.class}: #{e.message}" }
          nil
        end

        def send_ping(waiter)
          ping_id = SecureRandom.hex(8)
          timer = client.clock.schedule(client.options.fetch(:realtime_request_timeout) * 1000) do
            client.io.post do
              ping = @pings.delete(ping_id)
              next unless ping

              ping[:waiter].fail Ably::Exceptions::TimeoutError.new(
                "Ping timeout: no HEARTBEAT within #{client.options.fetch(:realtime_request_timeout)}s", 408, Codes::TIMEOUT
              ) # RTN13c
            end
          end
          @pings[ping_id] = { waiter: waiter, timer: timer, started: client.clock.monotonic_ms }
          write(action: :heartbeat, id: ping_id) # RTN13a, RTN13e
        end

        def fail_pings(error)
          exception = error.kind_of?(Exception) && !error.kind_of?(Ably::Models::ErrorInfo) ? error : state_error(error)
          @pings.each_value do |ping|
            ping[:timer]&.cancel
            ping[:waiter].fail exception
          end
          @pings = {}
          @deferred_pings.each { |waiter| waiter.fail exception }
          @deferred_pings = []
        end

        # ---- Heartbeats (RTN23a) ---------------------------------------------------------

        def activity_received
          restart_idle_timer if state == :connected
        end

        def restart_idle_timer
          interval = max_idle_interval_ms
          return cancel_timer(:idle) unless interval && interval.positive?

          timeout = (interval / 1000.0) + client.options.fetch(:realtime_request_timeout)
          schedule(:idle, timeout) do
            next unless state == :connected

            connection_lost(disconnected_error("No activity from Ably for #{timeout}s"))
          end
        end

        # ---- State -----------------------------------------------------------------------

        def transition(new_state, reason: nil, retry_in: nil)
          previous = @state
          @state = new_state
          change = Ably::Models::ConnectionStateChange.new(
            current: new_state, previous: previous, event: new_state, reason: reason, retry_in: retry_in
          )
          logger.debug { "Connection: #{previous} -> #{new_state}#{reason ? " (#{reason.message})" : ''}" }
          @connection.emit_state_change(change, @error_reason)
          after_transition(new_state, reason)
        end

        def emit(current, previous, reason, event:)
          change = Ably::Models::ConnectionStateChange.new(current: current, previous: previous, event: event, reason: reason)
          @connection.emit_state_change(change, @error_reason)
        end

        def after_transition(new_state, reason)
          case new_state
          when :suspended
            error = reason || suspended_error(nil)
            fail_all_messages(error) # RTN7e
            client.channels.connection_suspended(error) # RTL3c
            fail_connect_waiters(connection_suspended_error(error))
            fail_pings(error)
          when :disconnected
            nil
          end
        end

        def reset_connection_data
          cancel_all_timers
          @error_reason = nil
          @id = nil
          @key = nil
          @details = nil
          @msg_serial = 0
          @retry_count = 0
          @ttl_deadline = nil
          @token_renewed_in_cycle = false
        end

        def abandon_transport
          attempt = @attempt
          return unless attempt

          transport = attempt.transport
          handle = attempt.handle
          @attempt = nil
          @generation += 1
          cancel_timer(:attempt)
          if transport
            transport.close
          elsif handle.respond_to?(:abort)
            handle.abort
          end
        rescue StandardError => e
          logger.debug { "Connection: error closing the transport: #{e.message}" }
        end

        def stale?(attempt)
          !attempt.equal?(@attempt)
        end

        def fail_all_messages(error)
          exception = delivery_failed(error)
          (@pending + @queued).each { |pending| pending.waiter&.fail exception }
          @pending = []
          @queued = []
        end

        def fail_unqueueable_messages(error)
          fail_all_messages(error)
        end

        def complete_connect_waiters
          waiters = @connect_waiters
          @connect_waiters = []
          waiters.each(&:complete)
        end

        def fail_connect_waiters(error)
          waiters = @connect_waiters
          @connect_waiters = []
          waiters.each { |waiter| waiter.fail(error) }
        end

        def complete_close_waiters
          waiters = @close_waiters
          @close_waiters = []
          waiters.each(&:complete)
        end

        def complete_reauth_waiters(error)
          waiters = @reauth_waiters
          @reauth_waiters = []
          waiters.each { |waiter| error ? waiter.fail(connection_failed_error(error)) : waiter.complete }
        end

        def shuffled_fallback_hosts
          Array(client.fallback_hosts).shuffle
        end

        def token_error?(error)
          error && error.status_code.to_i == 401 && TOKEN_ERROR_CODES.include?(error.code.to_i)
        end

        def token_expired?(token)
          token.respond_to?(:expired?) && token.expires && token.expired?(from: Time.now)
        rescue StandardError
          false
        end

        # ---- Timers ----------------------------------------------------------------------

        def schedule(name, seconds, &block)
          cancel_timer(name)
          token = Object.new
          @timers[name] = [client.clock.schedule((seconds * 1000).round) do
            client.io.post do
              entry = @timers[name]
              next unless entry && entry.last.equal?(token)

              @timers.delete(name)
              block.call
            end
          end, token]
        end

        def cancel_timer(name)
          entry = @timers.delete(name)
          entry&.first&.cancel
          nil
        end

        def cancel_all_timers
          @timers.keys.each { |name| cancel_timer(name) }
        end

        # ---- Errors ----------------------------------------------------------------------

        def disconnected_error(message)
          Ably::Models::ErrorInfo.new(code: Codes::DISCONNECTED, status_code: 503, message: message)
        end

        def suspended_error(cause)
          return cause if cause && cause.code.to_i == Codes::CONNECTION_SUSPENDED

          Ably::Models::ErrorInfo.new(
            code: Codes::CONNECTION_SUSPENDED, status_code: 503,
            message: 'Connection to Ably suspended: unable to connect within connectionStateTtl', cause: cause
          )
        end

        def closed_error
          Ably::Models::ErrorInfo.new(code: Codes::CONNECTION_CLOSED, status_code: 400, message: 'Connection closed')
        end

        def state_error(error_info = nil)
          error_info ||= error_reason
          case state
          when :suspended
            Ably::Exceptions::ConnectionSuspended.new(message_for('Connection is suspended', error_info), 503, error_info&.code || Codes::CONNECTION_SUSPENDED)
          when :closing, :closed
            Ably::Exceptions::ConnectionClosed.new(message_for('Connection is closed', error_info), 400, Codes::CONNECTION_CLOSED)
          when :failed
            Ably::Exceptions::ConnectionFailed.new(message_for('Connection failed', error_info), error_info&.status_code || 400, error_info&.code || Codes::CONNECTION_FAILED)
          else
            invalid_state_error("The connection is #{state}")
          end
        end

        def message_for(prefix, error_info)
          error_info ? "#{prefix}: #{error_info.message}" : prefix
        end

        def invalid_state_error(message)
          Ably::Exceptions::InvalidState.new(message, 400, Codes::CONNECTION_FAILED)
        end

        def connection_failed_error(error_info)
          return error_info if error_info.kind_of?(Exception) && !error_info.kind_of?(Ably::Models::ErrorInfo)

          Ably::Exceptions::ConnectionFailed.new(
            error_info.message, error_info.status_code, error_info.code, error_info
          )
        end

        def connection_suspended_error(error_info)
          Ably::Exceptions::ConnectionSuspended.new(error_info.message, error_info.status_code || 503, error_info.code || Codes::CONNECTION_SUSPENDED)
        end

        # The error a failed publish raises: the server's ErrorInfo (itself an exception)
        # as it stands, so its message, code and cause are the server's (RTL6j, RTN7e).
        def delivery_failed(error_info)
          return error_info if error_info.kind_of?(Exception)

          Ably::Exceptions::MessageDeliveryFailed.new(error_info.to_s, 500, 50000)
        end

        def client
          @client
        end

        def logger
          client.logger
        end
      end

      # Hands the transport's events to the IO thread, tagged with the attempt they belong
      # to, so events from an abandoned attempt are dropped.
      #
      # @api private
      class TransportListener
        def initialize(manager, attempt, client)
          @manager = manager
          @attempt = attempt
          @client = client
        end

        def on_open(transport)
          @client.io.post { @manager.transport_opened(@attempt, transport) }
        end

        def on_frame(data, binary)
          @client.io.post { @manager.transport_frame(@attempt, data, binary) }
        end

        def on_ping
          @client.io.post { @manager.transport_ping(@attempt) }
        end

        def on_close(code = nil, reason = nil)
          @client.io.post { @manager.transport_closed(@attempt, code, reason) }
        end

        def on_error(error)
          @client.io.post { @manager.transport_failed(@attempt, error) }
        end
      end
    end
  end
end
