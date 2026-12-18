module Ably
  module PubSub
    module Realtime
      # RTB1: the delay before the next retry of a DISCONNECTED connection or a SUSPENDED
      # channel.
      #
      # @api private
      module Backoff
        module_function

        # RTB1a: min((n + 2) / 3, 2) for the nth retry, counting from 1.
        def backoff_coefficient(retry_count)
          [(retry_count + 2) / 3.0, 2.0].min
        end

        # RTB1b: a random number between 0.8 and 1.
        def jitter_coefficient
          0.8 + (rand * 0.2)
        end

        # The delay in seconds before the nth retry, from the initial retry timeout.
        def retry_delay(initial_timeout, retry_count)
          initial_timeout * backoff_coefficient(retry_count) * jitter_coefficient
        end
      end
    end
  end
end
