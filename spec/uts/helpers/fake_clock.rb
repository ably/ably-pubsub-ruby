# frozen_string_literal: true

module UTS
  # Controlled time for the specifications' +enable_fake_timers()+, +ADVANCE_TIME(ms)+ and
  # +WITH_CLOCK(test_clock)+.
  #
  # The REST client has no timers to fire, only the clock it reads, and it reads it as
  # +Time.now+, so that is what this moves: {#advance} shifts every later +Time.now+ by
  # the amount given. Real time keeps passing underneath, so the clock is never frozen
  # and nothing that waits on it (a mock's response timeout, say) can hang.
  # Process::CLOCK_MONOTONIC is not touched.
  class FakeClock
    attr_reader :offset

    def initialize
      @offset = 0.0
    end

    # Advances the clock by +ms+ milliseconds.
    def advance(ms)
      @offset += ms / 1000.0
    end

    # The clock's time as milliseconds since the epoch, as +test_clock.now()+ is in the
    # specifications.
    def now
      (Time.now.to_f * 1000).round
    end

    # @api private
    def shift(time)
      time + offset
    end
  end

  module Helpers
    # Installs a {FakeClock} for the rest of the test and returns it. The stub is
    # rspec-mocks', so it is removed when the test ends.
    def enable_fake_timers
      @uts_fake_clock ||= FakeClock.new.tap do |clock|
        allow(Time).to receive(:now).and_wrap_original { |original, *args, **kwargs| clock.shift(original.call(*args, **kwargs)) }
      end
    end

    # The specification's +ADVANCE_TIME(ms)+.
    def advance_time(ms)
      raise 'advance_time needs enable_fake_timers first' unless @uts_fake_clock

      @uts_fake_clock.advance(ms)
    end
  end
end
