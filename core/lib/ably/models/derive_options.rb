module Ably::Models
  # Options for a derived channel, which delivers only the messages of a channel that match a filter.
  #
  # @example
  #   options = Ably::Models::DeriveOptions.new(filter: "name == 'comment'")
  #   channel = client.channels.get_derived('chat', options)
  #
  # @spec DO1, DO2, RTS5
  #
  class DeriveOptions
    # @param filter [String] a JMESPath expression that a message must match (DO2a)
    #
    def initialize(filter:)
      @filter = filter
      freeze
    end

    # A JMESPath expression that a message must match to be delivered on the derived channel.
    #
    # @spec DO2a
    #
    # @return [String]
    #
    attr_reader :filter

    def ==(other)
      other.kind_of?(DeriveOptions) && filter == other.filter
    end
    alias_method :eql?, :==

    def hash
      filter.hash
    end

    def to_s
      "<#{self.class.name}: filter=#{filter.inspect}>"
    end
  end
end
