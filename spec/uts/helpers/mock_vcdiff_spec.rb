# frozen_string_literal: true

# Tests of the mock vcdiff encoder and decoders, against the examples of
# uts/realtime/unit/helpers/mock_vcdiff.md in ably/specification.

require 'uts/uts_helper'
require 'uts/helpers/mock_vcdiff'

RSpec.describe 'UTS helpers: mock vcdiff' do
  let(:encoder) { UTS::MockVCDiffEncoder.new }
  let(:decoder) { UTS::MockVCDiffDecoder.new }

  describe 'MockVCDiffEncoder' do
    it 'encodes text as two URI components' do
      expect(encoder.encode('hello world', 'goodbye world')).to eq('hello%20world/goodbye%20world')
    end

    it 'percent-encodes the separator inside text' do
      expect(encoder.encode('msg/1', 'msg/2')).to eq('msg%2F1/msg%2F2')
    end

    it 'percent-encodes multi-byte characters byte by byte' do
      expect(encoder.encode('é', 'ü')).to eq('%C3%A9/%C3%BC')
    end

    it 'encodes binary as two unpadded base64url values, as bytes' do
      delta = encoder.encode('Hello'.b, 'World'.b)

      expect(delta).to eq('SGVsbG8/V29ybGQ')
      expect(delta.encoding).to eq(Encoding::BINARY)
      expect(delta.bytes).to eq([0x53, 0x47, 0x56, 0x73, 0x62, 0x47, 0x38, 0x2F, 0x56, 0x32, 0x39, 0x79, 0x62, 0x47, 0x51])
    end

    it 'takes an Array of Integers as bytes' do
      expect(encoder.encode([0x48, 0x65, 0x6C, 0x6C, 0x6F], [0x57, 0x6F, 0x72, 0x6C, 0x64])).to eq('SGVsbG8/V29ybGQ')
    end

    it 'uses the URL-safe alphabet for binary' do
      expect(encoder.encode([0xFB, 0xFF].pack('C*'), [0xFF].pack('C*'))).to eq('-_8/_w')
    end

    it 'refuses a mix of text and binary' do
      expect { encoder.encode('text', 'bytes'.b) }.to raise_error(ArgumentError)
    end
  end

  describe 'MockVCDiffDecoder' do
    it 'round-trips text, given the base and delta as bytes' do
      delta = encoder.encode('hello world', 'goodbye world')

      result = decoder.decode(delta.b, 'hello world'.b)

      expect(result).to eq('goodbye world')
      expect(result.encoding).to eq(Encoding::BINARY)
    end

    it 'round-trips text containing the separator' do
      expect(decoder.decode(encoder.encode('msg/1', 'msg/2'), 'msg/1')).to eq('msg/2')
    end

    it 'round-trips multi-byte text' do
      expect(decoder.decode(encoder.encode('café', 'naïve'), 'café'.b).force_encoding(Encoding::UTF_8)).to eq('naïve')
    end

    it 'round-trips text that is also valid base64url' do
      expect(decoder.decode(encoder.encode('value-A', 'value-B'), 'value-A')).to eq('value-B')
    end

    it 'round-trips binary' do
      base = [0x48, 0x65, 0x6C, 0x6C, 0x6F].pack('C*')
      value = [0x57, 0x6F, 0x72, 0x6C, 0x64].pack('C*')

      expect(decoder.decode(encoder.encode(base, value), base).bytes).to eq([0x57, 0x6F, 0x72, 0x6C, 0x64])
    end

    it 'round-trips empty values' do
      expect(decoder.decode(encoder.encode('', ''), '')).to eq('')
      expect(decoder.decode(encoder.encode(''.b, 'x'.b), ''.b)).to eq('x')
    end

    it 'fails when the base does not match the delta' do
      delta = encoder.encode('hello', 'world')
      expect(delta).to eq('hello/world')

      expect { decoder.decode(delta, 'wrong') }.to raise_error(/Base mismatch/)
    end

    it 'fails when the binary base does not match the delta' do
      delta = encoder.encode('Hello'.b, 'World'.b)

      expect { decoder.decode(delta, 'Hellp'.b) }.to raise_error(/Base mismatch/)
    end

    it 'fails on a delta without exactly one separator' do
      expect { decoder.decode('no-separator', 'base') }.to raise_error(/Invalid delta format/)
      expect { decoder.decode('a/b/c', 'a') }.to raise_error(/Invalid delta format/)
    end

    it 'calls on_decode with the arguments it was given, before decoding' do
      calls = []
      recording = UTS::MockVCDiffDecoder.new(on_decode: ->(delta, base) { calls << { delta: delta, base: base } })
      delta = encoder.encode('hello world', 'goodbye world')

      recording.decode(delta, 'hello world'.b)

      expect(calls).to eq([{ delta: delta, base: 'hello world'.b }])
    end

    it 'fails the decode when on_decode raises' do
      failing = UTS::MockVCDiffDecoder.new(on_decode: ->(_delta, _base) { raise 'Simulated decode failure' })

      expect { failing.decode(encoder.encode('a', 'b'), 'a') }.to raise_error('Simulated decode failure')
    end
  end

  describe 'FailingMockVCDiffDecoder' do
    it 'fails every decode' do
      failing = UTS::FailingMockVCDiffDecoder.new

      expect { failing.decode(encoder.encode('a', 'b'), 'a') }.to raise_error('Simulated vcdiff decode failure')
    end
  end
end
