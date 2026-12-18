# frozen_string_literal: true

module UTS
  # Controlled time for the specifications' +enable_fake_timers()+, +ADVANCE_TIME(ms)+ and
  # +WITH_CLOCK(test_clock)+.
  #
  # Each test has one clock. The REST client reads only +Time.now+, which {#advance} shifts
  # once fake timers are on. The realtime client is also handed the clock itself, as its
  # private +:clock+ option, and takes every monotonic reading and every timer from it:
  # see "The clock seam" in spec/uts/README.md.
  #
  # Until {#fake!} the clock is real: {#monotonic_ms} is the process's monotonic clock and
  # timers fire on a scheduler thread when they fall due. After it, monotonic time stands
  # still except when {#advance} moves it, and timers fire only inside {#advance}, in due
  # order, each at its own due time, with the client settled (see {#on_settle}) before
  # and after each. Wall-clock time keeps passing underneath +Time.now+, so nothing that
  # waits on it can hang; Process::CLOCK_MONOTONIC itself is never touched.
  class FakeClock
    Timer = Struct.new(:due, :sequence, :block, :cancelled) do
      def cancel
        self.cancelled = true
        nil
      end

      def cancelled?
        cancelled ? true : false
      end
    end

    attr_reader :offset

    # Called with no arguments around each timer {#advance} fires; the realtime helpers
    # set it to process every client's pending events.
    attr_accessor :on_settle

    def initialize
      @offset = 0.0
      @fake = false
      @timers = []
      @sequence = 0
      @mutex = Mutex.new
      @condition = ConditionVariable.new
    end

    def fake?
      @fake
    end

    # Stops the clock, so time moves only through {#advance}. Timers already scheduled
    # keep their due times.
    def fake!
      @mutex.synchronize do
        next if @fake

        @frozen_ms = real_monotonic_ms
        @fake = true
        @condition.broadcast
      end
      self
    end

    # Advances the clock by +ms+ milliseconds, firing every timer that falls due on the way.
    def advance(ms)
      raise 'FakeClock#advance needs fake timers (enable_fake_timers) first' unless fake?

      target = monotonic_ms + ms
      loop do
        settle
        timer = next_due_timer(target)
        break unless timer

        move_to(timer.due)
        timer.block.call
      end
      move_to(target)
      settle
    end

    # The clock's time as milliseconds since the epoch, as +test_clock.now()+ is in the
    # specifications.
    def now
      (Time.now.to_f * 1000).round
    end

    # @api private: +Time.now+ while fake timers are on.
    def shift(time)
      time + offset
    end

    # The clock seam: monotonic milliseconds, for measuring intervals.
    def monotonic_ms
      @mutex.synchronize { @fake ? @frozen_ms : real_monotonic_ms }
    end

    # The clock seam: calls the block once, +delay_ms+ milliseconds from now, and returns
    # a timer whose +cancel+ stops it. The block runs on a thread that isn't the client's,
    # so it must only hand work to the client's IO thread.
    def schedule(delay_ms, &block)
      raise ArgumentError, 'FakeClock#schedule needs a block' unless block

      @mutex.synchronize do
        timer = Timer.new((@fake ? @frozen_ms : real_monotonic_ms) + [delay_ms, 0].max, @sequence += 1, block, false)
        @timers << timer
        start_scheduler unless @fake
        @condition.broadcast
        timer
      end
    end

    # Timers scheduled and neither fired nor cancelled.
    def pending_timers
      @mutex.synchronize { @timers.reject(&:cancelled?).sort_by { |timer| [timer.due, timer.sequence] } }
    end

    # @api private: stops the real-time scheduler thread at the end of a test.
    def stop
      thread = @mutex.synchronize do
        @stopped = true
        @condition.broadcast
        @scheduler
      end
      thread&.join(1)
    end

    private

    def settle
      on_settle&.call
    end

    def next_due_timer(target)
      @mutex.synchronize do
        @timers.reject!(&:cancelled?)
        timer = @timers.select { |candidate| candidate.due <= target }.min_by { |candidate| [candidate.due, candidate.sequence] }
        @timers.delete(timer) if timer
        timer
      end
    end

    def move_to(monotonic)
      @mutex.synchronize do
        step = monotonic - @frozen_ms
        return unless step.positive?

        @frozen_ms = monotonic
        @offset += step / 1000.0
      end
    end

    def real_monotonic_ms
      Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond)
    end

    # Fires timers as they fall due, until the clock is stopped or made fake.
    def start_scheduler
      return if @scheduler&.alive?

      @scheduler = Thread.new do
        Thread.current.name = 'uts-clock'
        Thread.current.report_on_exception = true
        run_scheduler
      end
    end

    def run_scheduler
      loop do
        timer = @mutex.synchronize do
          loop do
            return if @stopped || @fake

            @timers.reject!(&:cancelled?)
            first = @timers.min_by { |candidate| [candidate.due, candidate.sequence] }
            wait = first ? first.due - real_monotonic_ms : nil
            break @timers.delete(first) if first && wait <= 0

            @condition.wait(@mutex, wait && wait / 1000.0)
          end
        end
        timer.block.call
      end
    end
  end

  module Helpers
    # The test's clock. It runs in real time until {#enable_fake_timers}.
    def uts_clock
      @uts_clock ||= FakeClock.new
    end

    # Stops the test's clock for the rest of the test and returns it, so time moves only
    # through {#advance_time}. Also shifts +Time.now+ by the time advanced; the stub is
    # rspec-mocks', so it is removed when the test ends.
    def enable_fake_timers
      clock = uts_clock
      unless clock.fake?
        clock.fake!
        allow(Time).to receive(:now).and_wrap_original { |original, *args, **kwargs| clock.shift(original.call(*args, **kwargs)) }
      end
      clock
    end

    # The specification's +ADVANCE_TIME(ms)+: moves the clock on, firing each timer that
    # falls due, and processes the realtime clients' pending events after each.
    def advance_time(ms)
      raise 'advance_time needs enable_fake_timers first' unless uts_clock.fake?

      uts_clock.advance(ms)
    end
  end
end
