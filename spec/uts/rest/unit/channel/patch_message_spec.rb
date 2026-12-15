# frozen_string_literal: true

# Derived from uts/rest/unit/channel/patch_message.md in ably/specification.
#
# Spec points: RSL15, RSL15a, RSL15b, RSL15b1, RSL15e, RSL15g, RSL15h, MPD3, MPD3a, MPD3b,
# MPD3c, MPD3d, MPD3e
#
# ably-ruby implements neither RestChannel#patchMessage nor the MessagePatches types, so
# every test here is translated against the API RSL15 describes, as Channel#patch_message,
# and gated as a deviation. MessagePatches and its operations are written as Hashes, the
# form in which an ably-ruby Message takes every other nested attribute.

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/channel/patch_message' do
  # UTS: rest/unit/RSL15b1/patch-sends-patch-action-0
  it 'RSL15b, RSL15b1 - patchMessage sends PATCH with action MESSAGE_PATCH',
     deviation: 'RestChannel#patchMessage (RSL15, RSL15g, MPD3) is not implemented' do
    channel_name = "test-RSL15-patch-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    result = channel.patch_message(
      Ably::Models::Message.new(
        serial: 'msg-serial-1',
        patches: {
          data: [
            { op: 'append', path: '/content/0/text', data: ' more text' }
          ],
          extras: {
            headers: [
              { op: 'set', key: 'status', value: 'complete' },
              { op: 'remove', key: 'draft' }
            ]
          }
        }
      )
    )

    expect(captured_requests.length).to eq(1)

    request = captured_requests[0]
    expect(request.method).to eq('PATCH')
    expect(request.url.path).to eq('/channels/' + encode_uri_component(channel_name) + '/messages/msg-serial-1')

    body = JSON.parse(request.body)
    expect(body['action']).to eq(6) # MESSAGE_PATCH numeric value
    expect(body['serial']).to eq('msg-serial-1')
    expect(body['patches']['data']).to eq([
      { 'op' => 'append', 'path' => '/content/0/text', 'data' => ' more text' }
    ])
    expect(body['patches']['extras']['headers']).to eq([
      { 'op' => 'set', 'key' => 'status', 'value' => 'complete' },
      { 'op' => 'remove', 'key' => 'draft' }
    ])

    expect(result).to be_a(Ably::Models::UpdateDeleteResult)
    expect(result.version_serial).to eq('vs1')
  end

  # UTS: rest/unit/RSL15g/patch-values-encoded-json-0
  it 'RSL15g, MPD3 - patch operation values encoded with the JSON protocol',
     deviation: 'RestChannel#patchMessage (RSL15, RSL15g, MPD3) is not implemented' do
    channel_name = "test-RSL15g-json-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: false)
    channel = client.channels.get(channel_name)

    channel.patch_message(
      Ably::Models::Message.new(
        serial: 's1',
        patches: {
          data: [
            { op: 'append', path: '/text', data: 'lo' },
            { op: 'set', path: '/obj', data: { 'b' => 1 } },
            { op: 'set', path: '/list/-', data: [1, 2] },
            { op: 'set', path: '/count', data: 42 },
            { op: 'set', path: '/done', data: true },
            { op: 'set', path: '/cleared', data: nil },
            { op: 'remove', path: '/old' },
            { op: 'append', data: Base64.decode64('AQI=') }
          ]
        }
      )
    )

    ops = JSON.parse(captured_requests[0].body)['patches']['data']
    expect(ops.length).to eq(8)

    # MPD3a — string unchanged
    expect(ops[0]).to eq({ 'op' => 'append', 'path' => '/text', 'data' => 'lo' })

    # MPD3c — every other JSON value as JSON text
    expect(ops[1]['data']).to be_a(String)
    expect(JSON.parse(ops[1]['data'])).to eq({ 'b' => 1 })
    expect(ops[1]['encoding']).to eq('json')
    expect(JSON.parse(ops[2]['data'])).to eq([1, 2])
    expect(ops[2]['encoding']).to eq('json')
    expect(ops[3]['data']).to eq('42')
    expect(ops[3]['encoding']).to eq('json')
    expect(ops[4]['data']).to eq('true')
    expect(ops[4]['encoding']).to eq('json')
    expect(ops[5]['data']).to eq('null')
    expect(ops[5]['encoding']).to eq('json')

    # MPD3d — no data, no encoding
    expect(ops[6]).to eq({ 'op' => 'remove', 'path' => '/old' })

    # MPD3e — binary as Base64
    expect(ops[7]).to eq({ 'op' => 'append', 'data' => 'AQI=', 'encoding' => 'base64' })
  end

  # UTS: rest/unit/RSL15g/patch-values-encoded-msgpack-1
  it 'RSL15g, MPD3 - patch operation values encoded with the MessagePack protocol',
     deviation: 'RestChannel#patchMessage (RSL15, RSL15g, MPD3) is not implemented' do
    channel_name = "test-RSL15g-msgpack-#{random_id}"
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret', use_binary_protocol: true) # MessagePack
    channel = client.channels.get(channel_name)

    channel.patch_message(
      Ably::Models::Message.new(
        serial: 's1',
        patches: {
          data: [
            { op: 'append', path: '/text', data: 'lo' },
            { op: 'set', path: '/count', data: 42 },
            { op: 'append', data: Base64.decode64('AQI=') }
          ]
        }
      )
    )

    body = MessagePack.unpack(captured_requests[0].body)
    expect(body['action']).to eq(6)
    ops = body['patches']['data']

    expect(ops[0]['data']).to eq('lo')
    expect(ops[0]['encoding']).to be_nil

    # JSON value as a MessagePack string
    expect(ops[1]['data']).to be_a(String)
    expect(ops[1]['data'].encoding).to eq(Encoding::UTF_8)
    expect(ops[1]['data']).to eq('42')
    expect(ops[1]['encoding']).to eq('json')

    # binary as MessagePack binary
    expect(ops[2]['data'].encoding).to eq(Encoding::BINARY)
    expect(ops[2]['data']).to eq(Base64.decode64('AQI='))
    expect(ops[2]['encoding']).to be_nil
  end

  # UTS: rest/unit/MPD3b/patch-values-rejected-0
  it 'MPD3b - patchMessage fails on binary with a path, or an unsupported encoding',
     deviation: 'RestChannel#patchMessage (RSL15, RSL15g, MPD3) is not implemented' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get("test-MPD3b-#{random_id}")

    [
      { op: 'append', path: '/bin', data: Base64.decode64('AQI=') },
      { op: 'set', data: Base64.decode64('AQI='), encoding: 'json' },
      { op: 'set', path: '/a', data: 'x', encoding: 'utf-8' }
    ].each do |op|
      expect {
        channel.patch_message(Ably::Models::Message.new(serial: 's1', patches: { data: [op] }))
      }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
        expect(error.code).to eq(40013)
        expect(error.status).to eq(400)
      }
    end

    expect(captured_requests.length).to eq(0)
  end

  # UTS: rest/unit/RSL15h/patch-encrypted-channel-rejected-0
  it 'RSL15h - patchMessage fails on a channel with a cipher',
     deviation: 'RestChannel#patchMessage (RSL15, RSL15g, MPD3) is not implemented' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get(
      "test-RSL15h-#{random_id}",
      cipher: { key: Base64.decode64('WUP6u0K7MXI5Zeo0VppPwg=='), algorithm: 'aes', mode: 'cbc' }
    )

    expect {
      channel.patch_message(
        Ably::Models::Message.new(
          serial: 's1',
          patches: { data: [{ op: 'append', path: '/text', data: 'x' }] }
        )
      )
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40000)
      expect(error.status).to eq(400)
    }
    expect(captured_requests.length).to eq(0)

    # Other operations are still sent on an encrypted channel
    channel.update_message(Ably::Models::Message.new(serial: 's1', data: 'updated'))
    expect(captured_requests.length).to eq(1)
  end

  # UTS: rest/unit/RSL15a/patch-serial-required-0
  it 'RSL15a - patchMessage requires a serial',
     deviation: 'RestChannel#patchMessage (RSL15, RSL15g, MPD3) is not implemented' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, { 'versionSerial' => 'vs1' })
      end
    )
    client = rest_client(mock_http, key: 'appId.keyId:keySecret')
    channel = client.channels.get("test-RSL15a-patch-#{random_id}")

    expect {
      channel.patch_message(
        Ably::Models::Message.new(patches: { data: [{ op: 'append', path: '/text', data: 'x' }] })
      )
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40003)
    }

    expect(captured_requests.length).to eq(0)
  end
end
