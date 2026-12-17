# frozen_string_literal: true

require 'base64'

module UTS
  # The mock vcdiff encoder and decoders of uts/realtime/unit/helpers/mock_vcdiff.md.
  #
  # A delta is the base and the new value side by side, so a test can build one from known
  # values and the decoder can check it was handed the right base:
  #
  # - text: +encodeURIComponent(base) + "/" + encodeURIComponent(value)+, a UTF-8 String;
  # - binary: +base64url(base) + "/" + base64url(value)+ without padding, as bytes.
  #
  # In Ruby text and binary are both Strings, told apart by their encoding: a String whose
  # encoding is ASCII-8BIT is binary, any other String is text. An Array of Integers is
  # taken as bytes too, as the specification writes them.
  module MockVCDiff
    # The separator between the encoded base and the encoded value. Neither encoding ever
    # produces it.
    SEPARATOR = '/'

    module_function

    # JavaScript's encodeURIComponent: everything but A-Z a-z 0-9 - _ . ! ~ * ' ( ) is
    # percent-encoded, byte by byte of the UTF-8 form.
    def encode_uri_component(text)
      text.to_s.b.gsub(/[^A-Za-z0-9\-_.!~*'()]/) { |char| format('%%%02X', char.ord) }.force_encoding(Encoding::UTF_8)
    end

    # JavaScript's decodeURIComponent. Raises ArgumentError for a malformed escape.
    def decode_uri_component(text)
      raise ArgumentError, "malformed URI component #{text.inspect}" if text =~ /%(?![0-9A-Fa-f]{2})/

      decoded = text.b.gsub(/%([0-9A-Fa-f]{2})/) { [Regexp.last_match(1)].pack('H2') }.force_encoding(Encoding::UTF_8)
      raise ArgumentError, "URI component #{text.inspect} is not UTF-8" unless decoded.valid_encoding?

      decoded
    end

    def base64url_encode(bytes)
      Base64.urlsafe_encode64(bytes, padding: false)
    end

    # Raises ArgumentError unless +text+ is unpadded (or padded) base64url.
    def base64url_decode(text)
      raise ArgumentError, "not base64url: #{text.inspect}" unless text.match?(/\A[A-Za-z0-9\-_]*={0,2}\z/)

      Base64.urlsafe_decode64(text)
    end

    def binary?(value)
      value.kind_of?(Array) || value.encoding == Encoding::BINARY
    end

    def bytes(value)
      value.kind_of?(Array) ? value.pack('C*') : value.b
    end
  end

  # The specification's MockVCDiffEncoder, for building the delta payloads a test sends.
  class MockVCDiffEncoder
    # +encode(base, value)+. Text in gives the text delta, a UTF-8 String; binary in (see
    # {MockVCDiff}) gives the binary delta, an ASCII-8BIT String. Base and value must be
    # both text or both binary.
    def encode(base, value)
      if MockVCDiff.binary?(base) && MockVCDiff.binary?(value)
        encode_binary(base, value)
      elsif !MockVCDiff.binary?(base) && !MockVCDiff.binary?(value)
        encode_string(base, value)
      else
        raise ArgumentError, 'MockVCDiffEncoder: base and value must be both text or both binary'
      end
    end

    def encode_string(base, value)
      MockVCDiff.encode_uri_component(base) + MockVCDiff::SEPARATOR + MockVCDiff.encode_uri_component(value)
    end

    def encode_binary(base, value)
      (MockVCDiff.base64url_encode(MockVCDiff.bytes(base)) + MockVCDiff::SEPARATOR +
        MockVCDiff.base64url_encode(MockVCDiff.bytes(value))).b
    end
  end

  # The specification's MockVCDiffDecoder: a VCDiffDecoder (VD2a) for the client's
  # +plugins: { vcdiff: decoder }+ option.
  #
  # The client hands it bytes only, so it reads either kind of delta: it decodes the delta
  # as binary and as text, and returns the value from whichever reading's base matches the
  # base it was given. Every delta {MockVCDiffEncoder} makes has exactly one such reading.
  class MockVCDiffDecoder
    # +on_decode+, if given, is called with +(delta, base)+ as the client passed them before
    # anything is decoded. Whatever it raises fails the decode.
    def initialize(on_decode: nil)
      @on_decode = on_decode
    end

    # VD2a +decode(delta, base)+: the payload of the message the delta encodes, as an
    # ASCII-8BIT String. Raises if the delta is malformed or was not made from +base+.
    def decode(delta, base)
      @on_decode&.call(delta, base)

      delta = MockVCDiff.bytes(delta)
      base = MockVCDiff.bytes(base)
      parts = delta.split(MockVCDiff::SEPARATOR, -1)
      raise ArgumentError, 'Invalid delta format' unless parts.length == 2

      value = binary_reading(parts, base) || text_reading(parts, base)
      raise ArgumentError, 'Base mismatch: expected base does not match delta' unless value

      value
    end

    private

    def binary_reading(parts, base)
      encoded_base, encoded_value = parts
      return unless MockVCDiff.base64url_decode(encoded_base) == base

      MockVCDiff.base64url_decode(encoded_value)
    rescue ArgumentError
      nil
    end

    def text_reading(parts, base)
      encoded_base, encoded_value = parts.map { |part| part.dup.force_encoding(Encoding::UTF_8) }
      return unless MockVCDiff.decode_uri_component(encoded_base).b == base

      MockVCDiff.decode_uri_component(encoded_value).b
    rescue ArgumentError
      nil
    end
  end

  # The specification's FailingMockVCDiffDecoder, for the RTL18 recovery tests: every
  # decode fails.
  class FailingMockVCDiffDecoder
    def decode(_delta, _base)
      raise 'Simulated vcdiff decode failure'
    end
  end
end
