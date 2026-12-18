# frozen_string_literal: true

# Derived from uts/realtime/unit/channels/channel_options.md in ably/specification.
#
# Spec points: TB2, TB3, TB4, RTS3b, RTS3c, RTS3c1, RTS5, RTL16
#
# RealtimeChannelOptions is Ably::Models::ChannelOptions, with 2.x's readers: cipherParams
# is +cipher+ (TB2b's name), and attachOnSubscribe is +attach_on_subscribe+. A ChannelMode
# is a symbol (:publish, :subscribe). Channels#get, Channels#get_derived and
# Channel#set_options take the options as keywords: +get(name, params:, modes:, cipher:,
# attach_on_subscribe:)+. set_options blocks until the reattach it causes has finished.
# DeriveOptions is Ably::Models::DeriveOptions and withCipherKey is
# ChannelOptions.with_cipher_key; 2.x has neither, nor getDerived.

require 'uts/uts_helper'

RSpec.describe 'UTS realtime/unit/channels/channel_options' do
  # UTS: realtime/unit/TB2/channel-options-attributes-0
  it 'TB2 - ChannelOptions attributes' do
    options = Ably::Models::ChannelOptions.new

    expect(options.cipher).to be_nil
    expect(options.params).to be_nil
    expect(options.modes).to be_nil
    expect(options.attach_on_subscribe).to eq(true)
  end

  # UTS: realtime/unit/TB2c/options-with-params-0
  it 'TB2c - ChannelOptions with params' do
    options = Ably::Models::ChannelOptions.new(
      params: { 'rewind' => '1', 'delta' => 'vcdiff' }
    )

    expect(options.params['rewind']).to eq('1')
    expect(options.params['delta']).to eq('vcdiff')
  end

  # UTS: realtime/unit/TB2d/options-with-modes-0
  it 'TB2d - ChannelOptions with modes' do
    options = Ably::Models::ChannelOptions.new(
      modes: %i[publish subscribe]
    )

    expect(options.modes).to include(:publish)
    expect(options.modes).to include(:subscribe)
    expect(options.modes.length).to eq(2)
  end

  # UTS: realtime/unit/TB3/with-cipher-key-0
  it 'TB3 - withCipherKey constructor' do
    # 256-bit key as base64
    key = 'MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE='
    options = Ably::Models::ChannelOptions.with_cipher_key(key)

    expect(options.cipher).not_to be_nil
    expect(options.cipher.algorithm).to eq('aes')
    expect(options.cipher.key_length).to eq(256)
  end

  # UTS: realtime/unit/TB4/attach-on-subscribe-default-0
  it 'TB4 - attachOnSubscribe default' do
    options1 = Ably::Models::ChannelOptions.new
    options2 = Ably::Models::ChannelOptions.new(attach_on_subscribe: false)

    expect(options1.attach_on_subscribe).to eq(true)
    expect(options2.attach_on_subscribe).to eq(false)
  end

  # UTS: realtime/unit/RTS3b/options-set-on-new-0
  it 'RTS3b - Options set on new channel' do
    channel_name = "test-RTS3b-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    channel = client.channels.get(channel_name, params: { 'rewind' => '1' }, modes: [:subscribe])

    expect(channel.options.params['rewind']).to eq('1')
    expect(channel.options.modes).to include(:subscribe)
    close_client(client)
  end

  # UTS: realtime/unit/RTS3c/options-updated-existing-0
  it 'RTS3c - Options updated on existing channel (soft-deprecated)' do
    channel_name = "test-RTS3c-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    # Create channel with initial options
    channel = client.channels.get(channel_name, attach_on_subscribe: false)

    # Update with new options that don't require reattachment
    # NOTE: the specification leaves someKey undefined; any valid key will do, so this is
    # the 256-bit key of the TB3 test.
    some_key = Base64.decode64('MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE=')
    same_channel = client.channels.get(
      channel_name,
      cipher: Ably::Util::Crypto.get_default_params(key: some_key),
      attach_on_subscribe: true
    )

    expect(same_channel).to be(channel)
    expect(channel.options.cipher).not_to be_nil
    expect(channel.options.attach_on_subscribe).to eq(true)
    close_client(client)
  end

  # UTS: realtime/unit/RTS3c1/error-reattach-params-0
  it 'RTS3c1 - Error if options would trigger reattachment' do
    channel_name = "test-RTS3c1-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Create and attach channel
    channel = client.channels.get(channel_name)
    channel.attach
    expect(channel.state).to eq(:attached)

    # Try to update with options that require reattachment
    # (params triggers reattachment)
    expect {
      client.channels.get(channel_name, params: { 'rewind' => '1' })
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40000)
    }

    # Channel options should not have changed
    expect(channel.options.params).to be_nil
    close_client(client)
  end

  # UTS: realtime/unit/RTS3c1/error-reattach-modes-1
  it 'RTS3c1 - Error if modes change on attaching channel' do
    channel_name = "test-RTS3c1-attaching-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          # Do NOT respond — leave the channel ATTACHING
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    in_background { client.connect }
    await_state(client.connection, :connected)

    # Put channel in attaching state: the ATTACH is sent and never answered
    channel = client.channels.get(channel_name)
    in_background { channel.attach }
    await_state(channel, :attaching)

    # (modes triggers reattachment)
    expect {
      client.channels.get(channel_name, modes: [:subscribe])
    }.to raise_error(Ably::Exceptions::BaseAblyException) { |error|
      expect(error.code).to eq(40000)
    }
    close_client(client)
  end

  # UTS: realtime/unit/RTL16/set-options-updates-0
  it 'RTL16 - setOptions updates channel options' do
    channel_name = "test-RTL16-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)
    channel = client.channels.get(channel_name)

    channel.set_options(
      params: { 'delta' => 'vcdiff' },
      attach_on_subscribe: false
    )

    expect(channel.options.params['delta']).to eq('vcdiff')
    expect(channel.options.attach_on_subscribe).to eq(false)
    close_client(client)
  end

  # UTS: realtime/unit/RTL16a/triggers-reattach-0
  it 'RTL16a - setOptions triggers reattachment when needed' do
    channel_name = "test-RTL16a-#{random_id}"

    mock_ws = UTS::MockWebSocket.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: lambda do |msg|
        if msg.action == :attach
          mock_ws.send_to_client(
            action: :attached,
            channel: msg.channel
          )
        end
      end
    )

    client = realtime_client(mock_ws, key: 'appId.keyId:keySecret', auto_connect: false)
    in_background { client.connect }
    await_state(client.connection, :connected)

    channel = client.channels.get(channel_name)
    channel.attach
    expect(channel.state).to eq(:attached)

    state_changes = []
    channel.on { |change| state_changes << change }

    channel.set_options(
      params: { 'rewind' => '1' }
    )

    # The listener runs on the dispatch thread.
    process_pending_events

    # Should have gone through attaching state
    expect(state_changes.any? { |change| change.current == :attaching }).to be(true)
    expect(channel.state).to eq(:attached)
    expect(channel.options.params['rewind']).to eq('1')
    close_client(client)
  end

  # UTS: realtime/unit/RTS5a/creates-derived-channel-0
  it 'RTS5a - getDerived creates derived channel' do
    base_channel_name = "test-RTS5a-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    derive_options = Ably::Models::DeriveOptions.new(filter: "name == 'foo'")

    channel = client.channels.get_derived(base_channel_name, derive_options)

    # Channel name should be encoded with filter
    expect(channel.name).to start_with('[filter=')
    expect(channel.name).to end_with(']' + base_channel_name)
    close_client(client)
  end

  # UTS: realtime/unit/RTS5a1/filter-base64-encoded-0
  it 'RTS5a1 - Derived channel filter is base64 encoded' do
    base_channel_name = "test-RTS5a1-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    filter = "name == 'test'"
    derive_options = Ably::Models::DeriveOptions.new(filter: filter)

    channel = client.channels.get_derived(base_channel_name, derive_options)
    expected_encoded = Base64.strict_encode64(filter) # "bmFtZSA9PSAndGVzdCc="

    expect(channel.name).to eq('[filter=' + expected_encoded + ']' + base_channel_name)
    close_client(client)
  end

  # UTS: realtime/unit/RTS5a2/derived-with-params-0
  it 'RTS5a2 - Derived channel with params' do
    base_channel_name = "test-RTS5a2-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    derive_options = Ably::Models::DeriveOptions.new(filter: "type == 'message'")

    channel = client.channels.get_derived(
      base_channel_name,
      derive_options,
      params: { 'rewind' => '1', 'delta' => 'vcdiff' }
    )

    # Parse the channel name to extract the qualifier and base name
    # Expected format: [filter=<base64>?param1=val1&param2=val2]baseName
    expect(channel.name).to end_with(']' + base_channel_name)

    # Extract the qualifier (everything between [ and ])
    qualifier = channel.name[(channel.name.index('[') + 1)...channel.name.index(']')]

    # Verify filter is present
    expect(qualifier).to start_with('filter=')

    # Extract and parse params from qualifier (after the ?)
    if qualifier.include?('?')
      params_string = qualifier.split('?')[1]
      parsed_params = URI.decode_www_form(params_string).to_h
      expect(parsed_params['rewind']).to eq('1')
      expect(parsed_params['delta']).to eq('vcdiff')
      expect(parsed_params.length).to eq(2)
    else
      RSpec::Expectations.fail_with('Expected params in qualifier')
    end
    close_client(client)
  end

  # UTS: realtime/unit/RTS5/get-derived-with-options-0
  it 'RTS5 - getDerived with options sets them on channel' do
    base_channel_name = "test-RTS5-#{random_id}"

    client = realtime_client(key: 'appId.keyId:keySecret', auto_connect: false)

    derive_options = Ably::Models::DeriveOptions.new(filter: 'true')

    channel = client.channels.get_derived(
      base_channel_name,
      derive_options,
      modes: [:subscribe],
      attach_on_subscribe: false
    )

    expect(channel.options.modes).to include(:subscribe)
    expect(channel.options.attach_on_subscribe).to eq(false)
    close_client(client)
  end

  # UTS: realtime/unit/DO2a/filter-attribute-0
  it 'DO2a - DeriveOptions filter attribute' do
    derive_options = Ably::Models::DeriveOptions.new(filter: "name == 'event' && data.count > 10")

    expect(derive_options.filter).to eq("name == 'event' && data.count > 10")
  end
end
