# frozen_string_literal: true

# Tests of the realtime harness itself: the mock WebSocket, the wire encoding and the
# clock seam. They drive the seams directly, as the realtime client will, so they run
# without the client.

require 'uts/uts_helper'

RSpec.describe UTS::MockWebSocket do
  # Stands in for the client's side of the transport seam: records what it is told.
  let(:listener_class) do
    Class.new do
      attr_reader :log, :transport

      def initialize
        @log = Queue.new
      end

      def on_open(transport)
        @transport = transport
        @log << [:open]
      end

      def on_frame(data, binary)
        @log << [:frame, UTS::Wire.decode(data, binary)]
      end

      def on_ping
        @log << [:ping]
      end

      def on_close(code, reason)
        @log << [:close, code, reason]
      end

      def on_error(error)
        @log << [:error, error]
      end

      def next_entry
        Timeout.timeout(1) { @log.pop }
      end
    end
  end

  let(:listener) { listener_class.new }
  let(:json_url) { 'wss://main.realtime.ably.net/?key=appId.keyId%3AkeySecret&format=json&v=6' }
  let(:msgpack_url) { 'wss://main.realtime.ably.net/?key=appId.keyId%3AkeySecret&format=msgpack&v=6' }

  it 'answers a connection attempt from the handler and sends CONNECTED' do
    mock_ws = described_class.new(on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) })

    mock_ws.transport_factory.connect(json_url, listener)

    expect(listener.next_entry).to eq([:open])
    kind, message = listener.next_entry
    expect(kind).to eq(:frame)
    expect(message.action).to eq(:connected)
    expect(message.connection_id).to eq('test-connection-id')
    expect(message.connection_details.connection_key).to eq('test-connection-key')
    expect(message.connection_details.max_idle_interval).to eq(15_000)
    expect(mock_ws.events.map(&:type)).to eq(%i[connection_attempt connection_success message_to_client])
    expect(mock_ws.active_connection.url.query_params['key']).to eq('appId.keyId:keySecret')
    expect(mock_ws.active_connection.protocol).to eq('application/json')
  end

  it 'encodes for and decodes from a msgpack connection' do
    received = []
    frames = []
    mock_ws = described_class.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success(connected_message) },
      on_message_from_client: ->(msg) { received << msg },
      on_binary_data_frame: ->(bytes) { frames << bytes }
    )

    mock_ws.transport_factory.connect(msgpack_url, listener)
    listener.next_entry
    expect(listener.next_entry.last.action).to eq(:connected)

    listener.transport.send_frame(MessagePack.pack('action' => 10, 'channel' => 'ch'), binary: true)

    expect(mock_ws.active_connection.protocol).to eq('application/x-msgpack')
    expect(received.map(&:action)).to eq([:attach])
    expect(received.first.channel).to eq('ch')
    expect(MessagePack.unpack(frames.first)).to eq('action' => 10, 'channel' => 'ch')
  end

  it 'leaves an unanswered attempt for await_connection_attempt' do
    mock_ws = described_class.new

    mock_ws.transport_factory.connect(json_url, listener)
    mock_ws.transport_factory.connect(json_url, listener)
    first = mock_ws.await_connection_attempt
    second = mock_ws.await_connection_attempt
    first.respond_with_refused
    second.respond_with_dns_error

    expect(listener.next_entry.first(1)).to eq([:error])
    expect(listener.next_entry.last).to be_a(SocketError)
    expect(mock_ws.connection_attempts.size).to eq(2)
    expect(mock_ws.events.count { |event| event.type == :connection_failure }).to eq(2)
    expect { mock_ws.await_connection_attempt(timeout: 0.05) }.to raise_error(/no connection attempt/)
  end

  it 'tells the client nothing when an attempt times out' do
    mock_ws = described_class.new(on_connection_attempt: ->(conn) { conn.respond_with_timeout })

    mock_ws.transport_factory.connect(json_url, listener)

    expect(listener.log).to be_empty
    expect(mock_ws.events.last.type).to eq(:connection_failure)
    expect(mock_ws.active_connection).to be_nil
  end

  it 'opens, sends ERROR and closes for respond_with_error' do
    mock_ws = described_class.new(on_connection_attempt: ->(conn) { conn.respond_with_error(error_message(40_005, 'Invalid key')) })

    mock_ws.transport_factory.connect(json_url, listener)

    expect(listener.next_entry).to eq([:open])
    error = listener.next_entry.last
    expect(error.action).to eq(:error)
    expect(error.error.code).to eq(40_005)
    expect(error.error.status_code).to eq(400)
    expect(listener.next_entry.first).to eq(:close)
    expect(mock_ws.events.last.type).to eq(:server_disconnect)
  end

  it 'records server and client closes, and ignores sends on a closed connection' do
    mock_ws = described_class.new(on_connection_attempt: ->(conn) { conn.respond_with_success })
    mock_ws.transport_factory.connect(json_url, listener)
    first = mock_ws.active_connection
    mock_ws.simulate_disconnect

    mock_ws.transport_factory.connect(json_url, listener)
    second = mock_ws.active_connection
    listener.transport.close(1000, 'bye')
    first.send_to_client(heartbeat_message)

    expect(second).not_to equal(first)
    expect(mock_ws.events.map(&:type)).to eq(
      %i[connection_attempt connection_success server_disconnect connection_attempt connection_success client_close]
    )
    expect(mock_ws.await_client_close.to_h).to eq(code: 1000, reason: 'bye')
    expect(mock_ws.active_connection).to equal(second)
  end

  it 'returns each message from the client once, optionally by action' do
    mock_ws = described_class.new(on_connection_attempt: ->(conn) { conn.respond_with_success })
    mock_ws.transport_factory.connect(json_url, listener)
    listener.next_entry

    listener.transport.send_frame({ action: 10, channel: 'a' }.to_json)
    listener.transport.send_frame({ action: 17 }.to_json)
    listener.transport.send_frame({ action: 12, channel: 'a' }.to_json)

    expect(mock_ws.await_client_message(action: :auth).action).to eq(:auth)
    expect(mock_ws.await_next_message_from_client.action).to eq(:attach)
    expect(mock_ws.await_next_message_from_client.action).to eq(:detach)
    expect(mock_ws.messages_from_client.map(&:action)).to eq(%i[attach auth detach])
  end

  it 'answers CLOSE with CLOSED unless the handler replies or answer_close is off' do
    close_reply = lambda do |**mock_options, &setup|
      log = listener_class.new
      mock = described_class.new(on_connection_attempt: ->(conn) { conn.respond_with_success }, **mock_options)
      setup&.call(mock)
      mock.transport_factory.connect(json_url, log)
      log.next_entry
      log.transport.send_frame({ action: 7 }.to_json)
      log.log.empty? ? nil : log.next_entry.last.action
    end

    replying = close_reply.call do |mock|
      mock.on_message_from_client = ->(msg) { mock.send_to_client(action: :error) if msg.action == :close }
    end

    expect(close_reply.call).to eq(:closed)
    expect(replying).to eq(:error)
    expect(close_reply.call(answer_close: false)).to be_nil
  end

  it 'surfaces ping frames and raw sends' do
    mock_ws = described_class.new(on_connection_attempt: ->(conn) { conn.respond_with_success })
    mock_ws.transport_factory.connect(json_url, listener)
    listener.next_entry

    mock_ws.send_ping_frame
    mock_ws.active_connection.send_to_client_raw('action' => 254, 'unknownPayload' => 'x')

    expect(listener.next_entry).to eq([:ping])
    expect(listener.next_entry.last.to_h).to eq('action' => 254, 'unknownPayload' => 'x')
  end
end

RSpec.describe UTS::Wire do
  it 'camelises protocol fields but not application payloads' do
    wire = described_class.protocol_message(
      action: :message,
      channel: 'ch',
      msg_serial: 3,
      messages: [{ name: 'n', client_id: 'c', data: { snake_key: 1 }, extras: { headers: { some_header: 'v' } } }],
      'rawKey' => 1
    )

    expect(wire).to eq(
      'action' => 15, 'channel' => 'ch', 'msgSerial' => 3, 'rawKey' => 1,
      'messages' => [{ 'name' => 'n', 'clientId' => 'c', 'data' => { 'snake_key' => 1 },
                       'extras' => { 'headers' => { 'some_header' => 'v' } } }]
    )
  end

  it 'numbers every TR2 action' do
    expect(described_class.action_number(:pong)).to eq(23)
    expect(described_class.action_number(:annotation)).to eq(21)
    expect(described_class.action_name(254)).to eq(254)
  end
end

RSpec.describe 'UTS offline HTTP' do
  it 'finds the internet up and refuses everything else' do
    up = nil
    refused = nil
    mock_http = offline_mock_http
    adapter_client = Faraday.new { |f| f.adapter(*mock_http.adapter) }

    up = adapter_client.get('https://internet-up.ably-realtime.com/is-the-internet-up.txt')
    expect { adapter_client.get('https://main.realtime.ably.net/time') }.to raise_error(Faraday::ConnectionFailed) { |e| refused = e }

    expect(up.status).to eq(200)
    expect(up.body).to eq('yes')
    expect(refused).not_to be_nil
  end
end

RSpec.describe 'UTS clock seam' do
  it 'fires real-time timers on its own' do
    fired = Queue.new
    uts_clock.schedule(10) { fired << :fired }

    expect(Timeout.timeout(1) { fired.pop }).to eq(:fired)
  end

  it 'fires fake timers only inside advance, in due order, settling around each' do
    clock = enable_fake_timers
    log = []
    clock.on_settle = -> { log << :settle }
    start = clock.monotonic_ms
    clock.schedule(300) { log << [:b, clock.monotonic_ms - start] }
    clock.schedule(100) { log << [:a, clock.monotonic_ms - start] }
    cancelled = clock.schedule(200) { log << :cancelled }
    cancelled.cancel
    clock.schedule(500) { log << :late }

    expect(log).to be_empty
    advance_time(400)

    expect(log).to eq([:settle, [:a, 100.0], :settle, [:b, 300.0], :settle, :settle])
    expect(clock.monotonic_ms - start).to eq(400.0)
    expect(clock.pending_timers.size).to eq(1)
  end

  it 'fires a timer scheduled by a timer within the same advance' do
    clock = enable_fake_timers
    log = []
    clock.schedule(100) { log << :first; clock.schedule(50) { log << :second } }

    advance_time(200)

    expect(log).to eq(%i[first second])
  end

  it 'moves Time.now with the fake clock' do
    clock = enable_fake_timers
    before = clock.now

    advance_time(60_000)

    expect(clock.now - before).to be_between(60_000, 61_000)
  end
end
