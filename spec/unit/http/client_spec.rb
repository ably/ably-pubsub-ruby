# encoding: utf-8
require 'spec_helper'
require 'shared/client_initializer_behaviour'

describe Ably::PubSub::Http::Client do
  subject do
    Ably::Internal.create_http_client(client_options)
  end

  it_behaves_like 'a client initializer'

  context 'initializer options' do
    context 'TLS' do
      context 'disabled' do
        let(:client_options) { { key: 'appid.keyuid:keysecret', tls: false } }

        it 'fails for any operation with basic auth and attempting to send an API key over a non-secure connection (#RSA1)' do
          expect { subject.channel('a').publish('event', 'message') }.to raise_error(Ably::Exceptions::InsecureRequest) { |error|
            expect(error.code).to eq(40103)
            expect(error.status).to eq(401)
          }
        end
      end
    end

    context 'fallback_retry_timeout (#RSC15f)' do
      context 'default' do
        let(:client_options) { { key: 'appid.keyuid:keysecret' } }

        it 'is set to 10 minutes' do
          expect(subject.options.fetch(:fallback_retry_timeout)).to eql(10 * 60)
        end
      end

      context 'when provided' do
        let(:client_options) { { key: 'appid.keyuid:keysecret', fallback_retry_timeout: 30 } }

        it 'configures a new timeout' do
          expect(subject.options.fetch(:fallback_retry_timeout)).to eql(30)
        end
      end
    end

    context 'use agent' do
      context 'set agent to non-default value' do
        context 'default agent' do
          let(:client_options) { { key: 'appid.keyuid:keysecret' } }

          it 'should return default ably agent' do
            expect(subject.agent).to eq(Ably::AGENT)
          end
        end

        context 'custom agent' do
          let(:client_options) { { key: 'appid.keyuid:keysecret', agent: 'example-gem/1.1.4 ably-ruby/1.1.5 ruby/3.0.0' } }

          it 'should overwrite client.agent' do
            expect(subject.agent).to eq('example-gem/1.1.4 ably-ruby/1.1.5 ruby/3.0.0')
          end
        end
      end
    end

    context ':use_token_auth' do
      context 'set to false' do
        context 'with a key and :tls => false' do
          let(:client_options) { { use_token_auth: false, key: 'appid.keyuid:keysecret', tls: false } }

          it 'fails for any operation with basic auth and attempting to send an API key over a non-secure connection' do
            expect { subject.channel('a').publish('event', 'message') }.to raise_error(Ably::Exceptions::InsecureRequest) { |error|
              expect(error.code).to eq(40103)
              expect(error.status).to eq(401)
            }
          end
        end

        context 'without a key' do
          let(:client_options) { { use_token_auth: false } }

          it 'fails as a key is required if not using token auth' do
            expect { subject.channel('a').publish('event', 'message') }.to raise_error(ArgumentError)
          end
        end
      end

      context 'set to true' do
        context 'without a key or token' do
          let(:client_options) { { use_token_auth: true, key: true } }

          it 'fails as a key is required to issue tokens' do
            expect { subject.channel('a').publish('event', 'message') }.to raise_error(ArgumentError)
          end
        end
      end
    end

    context 'max_message_size' do
      context 'is not present' do
        let(:client_options) { { key: 'appid.keyuid:keysecret' } }

        it 'should return default 65536 (#TO3l8)' do
          expect(subject.max_message_size).to eq(Ably::PubSub::Http::Client::MAX_MESSAGE_SIZE)
        end
      end

      context 'is nil' do
        let(:client_options) { { key: 'appid.keyuid:keysecret', max_message_size: nil } }

        it 'should return default 65536 (#TO3l8)' do
          expect(Ably::PubSub::Http::Client::MAX_MESSAGE_SIZE).to eq(65536)
          expect(subject.max_message_size).to eq(Ably::PubSub::Http::Client::MAX_MESSAGE_SIZE)
        end
      end

      context 'is customized 131072 bytes' do
        let(:client_options) { { key: 'appid.keyuid:keysecret', max_message_size: 131072 } }

        it 'should return 131072' do
          expect(subject.max_message_size).to eq(131072)
        end
      end
    end
  end

  context 'request_id generation' do
    let(:client_options) { { key: 'appid.keyuid:keysecret', add_request_ids: true } }
    it 'includes request_id in URL' do
      expect(subject.add_request_ids).to eql(true)
    end
  end

  context '#request with a body containing binary data', :webmock do
    let(:binary_data) { "\xC5\x00\xFF".force_encoding(Encoding::ASCII_8BIT) }
    let(:body) { { channels: ['example'], messages: [{ name: 'update', data: binary_data, encoding: 'cipher+aes-256-cbc' }] } }
    let(:url) { %r{/messages\z} }

    context 'with the msgpack protocol' do
      let(:client_options) { { key: 'appid.keyuid:keysecret', use_binary_protocol: true } }

      before do
        stub_request(:post, url).
          with(body: body.to_msgpack).
          to_return(status: 201, body: '{}', headers: { 'Content-Type' => 'application/json' })
      end

      it 'sends the request' do
        expect(subject.request(:post, '/messages', {}, body)).to be_success
      end

      it 'measures the frame size using msgpack' do
        client = Ably::Internal.create_http_client(client_options.merge(max_frame_size: body.to_msgpack.bytesize - 1))
        expect { client.request(:post, '/messages', {}, body) }.to raise_error(Ably::Exceptions::MaxFrameSizeExceeded)
      end
    end

    context 'with the JSON protocol' do
      let(:client_options) { { key: 'appid.keyuid:keysecret', use_binary_protocol: false } }

      it 'raises UnsupportedDataType without sending the request' do
        expect { subject.request(:post, '/messages', {}, body) }.to raise_error(Ably::Exceptions::UnsupportedDataType) do |error|
          expect(error.code).to eql(Ably::Exceptions::Codes::INVALID_MESSAGE_DATA_OR_ENCODING)
        end
        expect(a_request(:post, url)).to_not have_been_made
      end
    end
  end

  context '#request frame size check with the JSON protocol', :webmock do
    let(:url) { %r{/messages\z} }

    def client_with_max_frame_size(max_frame_size)
      Ably::Internal.create_http_client(key: 'appid.keyuid:keysecret', use_binary_protocol: false, max_frame_size: max_frame_size)
    end

    before do
      stub_request(:post, url).to_return(status: 201, body: '{}', headers: { 'Content-Type' => 'application/json' })
    end

    context 'with a Hash body' do
      let(:body) { { name: 'update', data: 'payload' } }

      it 'measures the JSON encoding' do
        expect(client_with_max_frame_size(body.to_json.bytesize).request(:post, '/messages', {}, body)).to be_success
        expect { client_with_max_frame_size(body.to_json.bytesize - 1).request(:post, '/messages', {}, body) }.
          to raise_error(Ably::Exceptions::MaxFrameSizeExceeded)
      end
    end

    context 'with a pre-encoded String body' do
      let(:body) { '{"name":"update","data":"payload with \"quotes\""}' }

      it 'measures the String as sent, without re-encoding it' do
        expect(client_with_max_frame_size(body.bytesize).request(:post, '/messages', {}, body)).to be_success
        expect { client_with_max_frame_size(body.bytesize - 1).request(:post, '/messages', {}, body) }.
          to raise_error(Ably::Exceptions::MaxFrameSizeExceeded)
      end
    end
  end

  context 'push' do
    let(:client_options) { { key: 'appid.keyuid:keysecret' } }

    specify '#device is not supported and raises an exception' do
      expect { subject.device }.to raise_error Ably::Exceptions::PushNotificationsNotSupported
    end

    specify '#push returns a Push object' do
      expect(subject.push).to be_a(Ably::PubSub::Http::Push)
    end
  end
end
