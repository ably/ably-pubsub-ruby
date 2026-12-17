module Ably::Models
  # The annotations of a message, summarised by annotation type.
  #
  # @spec TM8
  #
  class MessageAnnotations
    include Ably::Modules::ModelCommon

    EMPTY_SUMMARY = {}.freeze
    private_constant :EMPTY_SUMMARY

    # @param attributes [Hash, nil] the wire attributes, of which only +summary+ is defined
    #
    def initialize(attributes = {})
      @hash_object = IdiomaticRubyWrapper((attributes || {}).clone, stop_at: [:summary])
      @hash_object.freeze
    end

    # The aggregated summaries of the message's annotations, keyed by annotation type. Each
    # summary is a Hash whose structure depends on the type; types the library doesn't know
    # are kept as they are. Empty when the message has no summary.
    #
    # @spec TM8a
    #
    # @return [Hash{String => Hash}]
    #
    def summary
      attributes[:summary] || EMPTY_SUMMARY
    end

    def attributes
      @hash_object
    end
  end
end
