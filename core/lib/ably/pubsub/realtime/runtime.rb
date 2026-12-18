module Ably
  module PubSub
    module Realtime
      # The threads and queues a realtime client runs on. Everything here is internal.
      #
      # A client owns one IO thread (+ably-io+), which owns all connection and channel
      # state, and one dispatch thread (+ably-dispatch+), which runs every listener in the
      # order the IO thread produced the events. Callers talk to the IO thread through its
      # queue and wait for its reply on a {Waiter}.
      #
      # @api private
      module Runtime
        # Counts the work a client has queued or running, so {Client#wait_until_idle} can
        # tell when it has none. Helper threads (token requests, connectivity checks) count
        # as busy while they run and as idle while they're blocked, waiting on the network
        # or on a test's mock.
        class Activity
          def initialize
            @mutex = Mutex.new
            @condition = ConditionVariable.new
            @count = 0
            @helpers = []
          end

          def increment
            @mutex.synchronize { @count += 1 }
          end

          def decrement
            @mutex.synchronize do
              @count -= 1
              @condition.broadcast if @count <= 0
            end
          end

          def track_helper(thread)
            @mutex.synchronize do
              @helpers.select!(&:alive?)
              @helpers << thread
            end
          end

          def idle?
            @mutex.synchronize { idle_locked? }
          end

          # Waits until idle, for at most +timeout+ seconds. Returns true if idle.
          def wait_until_idle(timeout)
            deadline = monotonic_now + timeout
            @mutex.synchronize do
              loop do
                # Idle must hold twice in a row, a moment apart: a helper thread can wake
                # from a wait and hand work over between two checks.
                if idle_locked?
                  @condition.wait(@mutex, 0.0005)
                  return true if idle_locked?
                end
                remaining = deadline - monotonic_now
                return false if remaining <= 0

                @condition.wait(@mutex, [remaining, 0.002].min)
              end
            end
          end

          private

          def idle_locked?
            @count <= 0 && @helpers.all? { |thread| !thread.alive? || thread.status == 'sleep' }
          end

          def monotonic_now
            Process.clock_gettime(Process::CLOCK_MONOTONIC)
          end
        end

        # A one-shot result: the IO thread completes it, a caller waits on it. Completing a
        # waiter that is already complete does nothing, so a late reply after a timeout is
        # dropped.
        class Waiter
          def initialize(client)
            @client = client
            @mutex = Mutex.new
            @condition = ConditionVariable.new
            @done = false
            @dispatch_blocked = false
            @timer = nil
            @callbacks = []
          end

          def complete(value = nil)
            finish(:ok, value)
          end

          def fail(error)
            finish(:error, error)
          end

          def done?
            @mutex.synchronize { @done }
          end

          def succeeded?
            @mutex.synchronize { @done && @outcome == :ok }
          end

          # Calls the block, on the completing thread, once the waiter completes; at once if
          # it already has. For internal chaining on the IO thread only.
          def on_complete(&block)
            run_now = @mutex.synchronize do
              @callbacks << block unless @done
              @done
            end
            block.call(@outcome, @value) if run_now
          end

          # Blocks until complete, then returns the value or raises the error. With
          # +timeout+ (seconds), raises {Ably::Exceptions::TimeoutError} once it passes;
          # the operation itself carries on.
          def wait(timeout = nil, description = 'operation')
            if timeout
              @timer = @client.clock.schedule((timeout * 1000).round) do
                fail Ably::Exceptions::TimeoutError.new(
                  "#{description} did not complete within #{timeout}s; it may still complete", 408, 50003
                )
              end
            end
            on_dispatch_thread = @client.dispatcher.dispatch_thread?
            @mutex.synchronize do
              unless @done
                if on_dispatch_thread
                  # A listener waiting here doesn't keep the client busy; whoever completes
                  # the waiter makes it busy again before it resumes.
                  @dispatch_blocked = true
                  @client.activity.decrement
                end
                @condition.wait(@mutex) until @done
              end
            end
            Thread.current[:ably_state_view] = nil if on_dispatch_thread
            raise @value if @outcome == :error

            @value
          end

          private

          def finish(outcome, value)
            callbacks = @mutex.synchronize do
              return false if @done

              @done = true
              @outcome = outcome
              @value = value
              if @dispatch_blocked
                @dispatch_blocked = false
                @client.activity.increment
              end
              @condition.broadcast
              @callbacks.tap { @callbacks = [] }
            end
            @timer&.cancel
            callbacks.each { |callback| callback.call(outcome, value) }
            true
          end
        end

        # A thread that runs queued blocks one at a time, in order.
        class SerialThread
          def initialize(name, activity, logger)
            @name = name
            @activity = activity
            @logger = logger
            @mutex = Mutex.new
            @condition = ConditionVariable.new
            @queue = []
            @thread = nil
          end

          attr_reader :thread

          def post(&block)
            @activity.increment
            @mutex.synchronize do
              @queue << block
              start_locked unless @thread&.alive?
              @condition.signal
            end
            nil
          end

          def current?
            Thread.current.equal?(@thread)
          end

          # After fork, the thread is gone; forget the work queued for it.
          # @api private
          def reset_after_fork
            @mutex = Mutex.new
            @condition = ConditionVariable.new
            @queue.size.times { @activity.decrement }
            @queue = []
            @thread = nil
          end

          private

          def start_locked
            @thread = Thread.new { run }
            @thread.name = @name
            @thread.report_on_exception = false
          end

          def run
            loop do
              block = @mutex.synchronize do
                @condition.wait(@mutex) while @queue.empty?
                @queue.shift
              end
              begin
                execute(block)
              rescue Exception => e # rubocop:disable Lint/RescueException
                raise if e.kind_of?(SystemExit) || e.kind_of?(Interrupt) || e.kind_of?(NoMemoryError)

                @logger.error { "#{@name}: #{e.class}: #{e.message}\n#{Array(e.backtrace).first(15).join("\n")}" }
              ensure
                @activity.decrement
              end
            end
          end

          def execute(block)
            block.call
          end
        end

        # The IO thread: every connection and channel state change happens on it.
        class IOLoop < SerialThread
          def initialize(activity, logger)
            super('ably-io', activity, logger)
          end
        end

        # The dispatch thread: runs listeners, one at a time, in order.
        class Dispatcher < SerialThread
          def initialize(activity, logger, callback_wrapper)
            super('ably-dispatch', activity, logger)
            @callback_wrapper = callback_wrapper
          end

          def dispatch_thread?
            current?
          end

          # Runs +callback+ with +args+ on the dispatch thread. +view+ (an object and the
          # state change it emitted) makes that object's state read as of the change while
          # the callback runs.
          def dispatch(callback, args, view = nil)
            post do
              Thread.current[:ably_state_view] = view
              begin
                if @callback_wrapper
                  @callback_wrapper.call { callback.call(*args) }
                else
                  callback.call(*args)
                end
              rescue StandardError => e
                @logger.error do
                  "Ably: a listener raised #{e.class}: #{e.message}\n#{Array(e.backtrace).first(15).join("\n")}"
                end
              ensure
                Thread.current[:ably_state_view] = nil
              end
            end
          end
        end

        # The default clock: the process's monotonic clock, and timers that fire on one
        # scheduler thread (+ably-timer+). Timer blocks only hand work to the IO thread.
        class SystemClock
          Timer = Struct.new(:due, :sequence, :block, :cancelled) do
            def cancel
              self.cancelled = true
              nil
            end
          end

          def initialize
            @mutex = Mutex.new
            @condition = ConditionVariable.new
            @timers = []
            @sequence = 0
            @thread = nil
          end

          def monotonic_ms
            Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond)
          end

          def schedule(delay_ms, &block)
            @mutex.synchronize do
              timer = Timer.new(monotonic_ms + [delay_ms, 0].max, @sequence += 1, block, false)
              @timers << timer
              unless @thread&.alive?
                @thread = Thread.new { run }
                @thread.name = 'ably-timer'
                @thread.report_on_exception = false
              end
              @condition.signal
              timer
            end
          end

          # @api private
          def reset_after_fork
            @mutex = Mutex.new
            @condition = ConditionVariable.new
            @thread = nil
          end

          private

          def run
            loop do
              timer = @mutex.synchronize do
                loop do
                  @timers.reject!(&:cancelled)
                  first = @timers.min_by { |candidate| [candidate.due, candidate.sequence] }
                  wait = first && (first.due - monotonic_ms)
                  break @timers.delete(first) if first && wait <= 0

                  @condition.wait(@mutex, wait && (wait / 1000.0))
                end
              end
              begin
                timer.block.call
              rescue StandardError
                nil
              end
            end
          end
        end
      end
    end
  end
end
