# frozen_string_literal: true

module UTS
  # Helpers available in every derived test.
  module Helpers
    # The key the specifications give a client when the key's value does not matter.
    DEFAULT_KEY = 'appId.keyId:keySecret'

    # The specification's +install_mock(mock_http)+ followed by
    # +Rest(options: ClientOptions(...))+: a REST client whose every HTTP request, authUrl
    # requests included, is served by +mock_http+.
    #
    # Options are the library's own, so snake_case: +use_binary_protocol+, +use_token_auth+,
    # +auth_callback+ and so on. The key defaults to {DEFAULT_KEY} unless some other
    # credential is given; pass +key: nil+ to construct a client with none. Logging is off
    # unless the test passes +logger+ or +log_level+, or UTS_LOG_LEVEL is set.
    def rest_client(mock_http, **options)
      credentials = %i[key token token_details auth_callback auth_url]
      options = { key: DEFAULT_KEY }.merge(options) unless credentials.any? { |name| options.key?(name) }
      # Quiet unless the test is about logging (the library logs retries at WARN), or a
      # developer debugging it sets UTS_LOG_LEVEL.
      options = { log_level: Realtime.log_level }.merge(options) unless options.key?(:logger) || options.key?(:log_level)
      options = options.compact
      Ably::PubSub::Server.create_http_client(options.merge(http_adapter: mock_http.adapter))
    end

    # Runs the block on another thread and returns the thread, whose +value+ is the
    # block's result or re-raises what it raised. This is the specification's
    # +future = client.operation()+ in the await pattern: the request blocks its thread
    # until the test answers it through +mock_http.await_request+.
    #
    # It returns once the thread has blocked or finished. A blocking call blocks only
    # after it has handed its command to the client, so a test that goes on to answer
    # the call, process pending events or advance time never overtakes it.
    def in_background(&block)
      thread = Thread.new(&block)
      thread.report_on_exception = false
      uts_background_threads << thread
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      Thread.pass while thread.status == 'run' && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
      thread
    end

    # @api private
    def uts_background_threads
      @uts_background_threads ||= []
    end
  end
end
