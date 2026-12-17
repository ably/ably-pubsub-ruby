module Ably
  module PubSub
    module Realtime
      # Authentication for the realtime client. It shares its token state with the client's
      # HTTP client; {#authorize} also applies the new token to the connection (RTC8).
      class Auth
        extend Forwardable

        def_delegators :rest_auth, :client_id, :client_id_validated?, :token_client_id_allowed?,
                       :configure_client_id, :can_assume_client_id?, :has_client_id?, :key, :key_name,
                       :key_secret, :options, :auth_options, :token_params, :current_token_details, :token,
                       :using_basic_auth?, :using_token_auth?, :token_renewable?, :create_token_request,
                       :request_token, :authentication_security_requirements_met?, :client_id_for_request,
                       :auth_header, :extra_auth_headers

        # The largest token string an authCallback or authUrl may return (RSA4f).
        MAX_TOKEN_LENGTH = 128 * 1024

        # @api private
        def initialize(client)
          @client = client
        end

        # Obtains a new token and applies it to the connection (RTC8), blocking until the
        # connection has accepted it: an AUTH answered with CONNECTED when connected
        # (RTC8a), or a new connection otherwise (RTC8b, RTC8c).
        #
        # @return [Ably::Models::TokenDetails]
        def authorize(token_params = nil, auth_options = nil, timeout: nil, &block)
          raise ArgumentError, 'Auth#authorize blocks and returns its result; it no longer takes a block' if block

          token = begin
            rest_auth.authorize(token_params, auth_options)
          rescue StandardError => e
            error = client.connection.manager.auth_error(e)
            client.io.post { client.connection.manager.auth_failed(error) } # RSA4d1
            raise Ably::Exceptions::AuthenticationFailed.new(error.message, error.status_code, error.code, e)
          end
          validate_token!(token)
          waiter = Runtime::Waiter.new(client)
          client.io.post { client.connection.manager.reauthorize(waiter) }
          waiter.wait(timeout, 'authorize')
          token
        end

        # @api private: a new token for the connection, from the authCallback, authUrl or
        # key. Runs on the auth helper thread. Raises on any failure, including a token in
        # an invalid format (RSA4f).
        def renew_token
          token = rest_auth.authorize
          validate_token!(token)
          token
        end

        # @api private: forget the current token, so the next connection gets a new one.
        def discard_token
          rest_auth.instance_variable_set(:@current_token_details, nil)
        end

        private

        attr_reader :client

        def rest_auth
          client.rest_client.auth
        end

        def validate_token!(token)
          unless token.kind_of?(Ably::Models::TokenDetails) && token.token.kind_of?(String) && !token.token.empty?
            raise Ably::Exceptions::InvalidTokenRequest.new('The token from authCallback or authUrl is not a valid format', 401, 40170)
          end
          return unless token.token.bytesize > MAX_TOKEN_LENGTH

          raise Ably::Exceptions::InvalidTokenRequest.new(
            "The token is #{token.token.bytesize} bytes; tokens must be no longer than 128KiB", 401, 40170
          )
        end
      end
    end
  end
end
