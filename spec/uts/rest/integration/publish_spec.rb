# frozen_string_literal: true

# Derived from uts/rest/integration/publish.md in ably/specification.
#
# Spec points: RSL1d, RSL1l1, RSL1m4, RSL1n, RSL1k5

require 'uts/uts_helper'

RSpec.describe 'UTS rest/integration/publish' do
  with_protocol_variants do
    # UTS: rest/integration/RSL1d/publish-failure-error-0
    it 'RSL1d - Error indication on publish failure' do
      channel_name = "forbidden-channel-#{random_id}" # not in the restricted key's capability

      restricted_client = sandbox_rest_client(sandbox.key(2).key_str, use_binary_protocol: use_binary_protocol)
      restricted_channel = restricted_client.channels.get(channel_name)

      expect { restricted_channel.publish('event', 'data') }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
        expect(error.code).to eq(40160)
        expect(error.status).to eq(401)
      }
    end

    # UTS: rest/integration/RSL1n/publish-result-serials-0
    it 'RSL1n - PublishResult contains serials' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get("test-serials-#{random_id}")

      result1 = channel.publish('event1', 'data1')

      expect(result1.serials).to be_a(Array)
      expect(result1.serials.length).to eq(1)
      expect(result1.serials[0]).to be_a(String)
      expect(result1.serials[0].length).to be > 0

      result2 = channel.publish([
        Ably::Models::Message(name: 'event2', data: 'data2'),
        Ably::Models::Message(name: 'event3', data: 'data3'),
        Ably::Models::Message(name: 'event4', data: 'data4')
      ])

      expect(result2.serials.length).to eq(3)
      result2.serials.each do |serial|
        expect(serial).to be_a(String)
        expect(serial.length).to be > 0
      end
      expect(result2.serials.uniq.length).to eq(result2.serials.length)
    end

    # UTS: rest/integration/RSL1k5/idempotent-client-ids-0
    it 'RSL1k5 - Idempotent publish with client-supplied IDs' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get("idempotent-explicit-#{random_id}")

      fixed_id = "client-supplied-id-#{random_id}"

      (1..3).each do |i|
        channel.publish(Ably::Models::Message(id: fixed_id, name: 'event', data: "data-#{i}"))
      end

      history = poll_until('message in history', interval: 0.5, timeout: 10) do
        result = channel.history
        result.items.length > 0 ? result : nil
      end

      expect(history.items.length).to eq(1)
      expect(history.items[0].id).to eq(fixed_id)
      expect(history.items[0].data).to eq('data-1')
    end

    # UTS: rest/integration/RSL1l1/publish-params-force-nack-0
    it 'RSL1l1 - Publish params with _forceNack' do
      client = sandbox_rest_client(sandbox.key_str, use_binary_protocol: use_binary_protocol)
      channel = client.channels.get("force-nack-test-#{random_id}")

      expect {
        channel.publish(Ably::Models::Message(name: 'event', data: 'data'), { '_forceNack' => 'true' })
      }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
        expect(error.code).to eq(40099)
      }
    end

    # UTS: rest/integration/RSL1m4/clientid-mismatch-rejected-0
    it 'RSL1m4 - ClientId mismatch rejection' do
      # UTS SPEC ERROR: the specification gets the token from requestToken(), but an Ably
      # Token can't carry the x-ably-clientType claim, and Ably refuses a token without it
      # from the server package's clients with 40167. A JWT carrying the same clientId and
      # the claim is used instead. Raised as ably/specification#617.
      key = sandbox.key(0)
      jwt = generate_jwt(key_name: key.key_name, key_secret: key.key_secret, ttl: 3_600_000,
                         client_id: 'authenticated-client-id', client_type: UTS::SDK_CLIENT_TYPE)

      token_client = sandbox_rest_client(token: jwt, use_binary_protocol: use_binary_protocol)
      channel = token_client.channels.get("clientid-mismatch-#{random_id}")

      expect {
        channel.publish(Ably::Models::Message(name: 'event', data: 'data', client_id: 'different-client-id'))
      }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
        expect(error.code).to eq(40012)
        expect(error.status).to eq(400)
      }
    end
  end
end
