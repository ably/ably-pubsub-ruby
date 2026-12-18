# Universal Test Specifications

Tests here are derived from the pseudocode specifications in the
[ably/specification](https://github.com/ably/specification) repository under `uts/`.
They are mechanical translations: each names the spec point it covers and carries a
`# UTS: <id>` comment with the Test ID of the specification it came from.

Read `uts/docs/writing-derived-tests.md` in the specification repository before adding
or changing tests here, and `uts/docs/integration-testing.md` for the integration tier.
Record anything that departs from a specification in [deviations.md](deviations.md).

The REST tests are derived from ably/specification at `33505500`, except the proxy tests
(`96c5bbfe`) and the three RSC18 tests in `rest_client_spec.rb` (`7e368041`). To
re-derive, diff `uts/rest` from that commit to the new one, update the affected tests, and
record the new commit here and at the top of [deviations.md](deviations.md).

The derived tests don't depend on `spec/spec_helper.rb`. They load
[uts_helper.rb](uts_helper.rb) instead, which brings in neither WebMock nor the legacy
support files.

## Layout

A specification at `uts/<tier>/<path>/<name>.md` becomes
`spec/uts/<tier>/<path>/<name>_spec.rb`. For example,
`uts/rest/unit/auth/token_renewal.md` becomes
`spec/uts/rest/unit/auth/token_renewal_spec.rb`.

```
helpers/                uts/*/helpers: the infrastructure the specifications assume, and tests of it
rest/unit/              uts/rest/unit: every request is served by a mock, no network
rest/integration/       uts/rest/integration: runs against the Ably sandbox
realtime/unit/          uts/realtime/unit: a mock WebSocket and a fake clock, no network
realtime/integration/   uts/realtime/integration: runs against the Ably sandbox
*/integration/proxy/    uts/*/integration/proxy: the sandbox, through ably/uts-proxy
```

A realtime specification named `*_test.md` drops the `_test`:
`uts/realtime/unit/connection/auto_connect_test.md` becomes
`spec/uts/realtime/unit/connection/auto_connect_spec.rb`.

## Running

```
bundle exec rspec spec/uts/rest/unit spec/uts/helpers   # offline
bundle exec rspec spec/uts/realtime/unit                # offline
bundle exec rspec spec/uts/rest/integration             # needs network access
bundle exec rspec spec/uts/realtime/integration         # needs network access
bundle exec rspec spec/uts                              # everything
```

The integration directories include their `proxy/` tests. To leave those out, add
`--exclude-pattern '**/proxy/**'`.

To see a client's log while debugging a test, set `UTS_LOG_LEVEL` (`debug`, `info`,
...). It is off by default.

Tests that record a deviation or a fault in a specification are skipped by default.
To run them, set `RUN_DEVIATIONS`:

```
RUN_DEVIATIONS=1 bundle exec rspec spec/uts
```

Every gated test is expected to fail when it runs. A gated test that passes no longer
records a deviation, and its gate should come off.

## Anatomy of a derived test

```ruby
# frozen_string_literal: true

# Derived from uts/rest/unit/time.md in ably/specification.
#
# Spec points: RSC16

require 'uts/uts_helper'

RSpec.describe 'UTS rest/unit/time' do
  # UTS: rest/unit/RSC16/returns-server-time-0
  it 'RSC16 - time() returns server time' do
    captured_requests = []

    mock_http = UTS::MockHttpClient.new(
      on_connection_attempt: ->(conn) { conn.respond_with_success },
      on_request: lambda do |req|
        captured_requests << req
        req.respond_with(200, [1704067200000])
      end
    )
    client = rest_client(mock_http, key: 'app.key:secret')

    result = client.time

    expect(result).to be_a(Time)
  end
end
```

- Name the top-level group `'UTS <tier>/<path>/<name>'`, after the specification file.
- Put the `# UTS:` comment, carrying the Test ID verbatim, immediately above each `it`.
- Each test is named after its spec point and the specification's heading for it.
- Write one test per Test ID, with the specification's setup, steps and assertions.
  Don't merge, skip or optimise tests.
- Keep `captured_requests` as a local array that the handler appends to, as the
  specifications do.
- Always pass `on_connection_attempt`, even when it only lets the connection succeed.

## Mapping pseudocode to Ruby

| Pseudocode | Ruby |
|---|---|
| `install_mock(m)` + `Rest(options: ClientOptions(...))` | `rest_client(m, ...)` |
| `uninstall_mock()` | nothing: each test builds its own mock and client |
| `ClientOptions(key: "app.key:secret")` | `key: 'app.key:secret'`. Without a credential, `rest_client` uses `'appId.keyId:keySecret'` |
| `useBinaryProtocol` / `useTokenAuth` / `authCallback` / `clientId` / `httpRequestTimeout` | `use_binary_protocol` / `use_token_auth` / `auth_callback` / `client_id` / `http_request_timeout`: options are snake_case, so check `Ably::PubSub::Http::Client#initialize` and `Ably::Auth` for the name |
| `AWAIT client.op()` | `client.op`: the REST client is synchronous |
| `AWAIT client.op() FAILS WITH error` | `expect { client.op }.to raise_error(Ably::Exceptions::BaseAblyException) { \|error\| ... }` |
| `error.code` / `error.statusCode` / `error.message` | `error.code` / `error.status` / `error.message` |
| `request.url.path`, `request.path`, `request.url.host`, `request.url.queryParams` | `request.url.path`, `request.path`, `request.url.host`, `request.url.query_params` (a Hash of Strings) |
| `request.headers["X"]`, `"X" IN request.headers` | `request.headers['X']`, `expect(request.headers).to include('X')`. Header names match case-insensitively |
| `parse_json(request.body)` / `msgpack_decode(request.body)` | `JSON.parse(request.body)` / `MessagePack.unpack(request.body)` |
| `future = client.op()` then `mock_http.await_request()` | `future = in_background { client.op }`, then `mock_http.await_request`, then `future.value` |
| `enable_fake_timers()` / `ADVANCE_TIME(ms)` / `WITH_CLOCK(c)` and `c.now()` / `c.advance(ms)` | `clock = enable_fake_timers` / `advance_time(ms)` / `clock.now` / `clock.advance(ms)`. These shift `Time.now` for the rest of the test |
| `process_pending_events()` | nothing: a REST call has finished when it returns |
| `TokenDetails(...)`, `TokenRequest(...)` | `Ably::Models::TokenDetails.new(...)`, `Ably::Models::TokenRequest.new(...)` with wire (camelCase) attribute names |
| `encode_uri_component(x)` / `now()` | `encode_uri_component(x)` / `now_ms`. `as_ms(time)` turns a Ruby `Time` into milliseconds |
| `"Bearer " + token` in an assertion | `bearer(token)`: ably-ruby always Base64-encodes the token, which RSA3b allows |
| `parse_json(request.body)` for a single published message | `published_messages(request)`: ably-ruby sends one message as an object, not an array of one |
| `generate_jwt(...)` | `generate_jwt(key_name:, key_secret:, ttl:, client_id:, capability:, expires_at:, issued_at:, client_type:)`. Integration tests pass `client_type: UTS::SDK_CLIENT_TYPE` (see deviations.md) |
| `logHandler` | a `::Logger` passed as `logger:`, with a formatter that records each line |

Absent values are `nil`. A DateTime in the pseudocode is a Ruby `Time`.

## The mock

[helpers/mock_http.rb](helpers/mock_http.rb) implements
`uts/rest/unit/helpers/mock_http.md`. A client reaches it through the private
`:http_adapter` client option, which `rest_client` sets. That makes it the client's
Faraday adapter, so authUrl requests go through it too, and nothing is global.

Every request first raises a `PendingConnection` (`host`, `port`, `tls`, `timestamp`).
If the test answers with `respond_with_success`, a `PendingRequest` follows. The other
answers are `respond_with_refused`, `respond_with_dns_error` and `respond_with_timeout`,
which raise what a real adapter would and record no request.

`PendingRequest` carries `method` (`'GET'`), `url`, `path`, `headers`, `body` (the
raw bytes) and `timestamp`. It's answered by one of these:

- `respond_with(status, body, headers)`: a Hash or Array body is encoded as the
  request's `Accept` header asked for, or as the `Content-Type` in `headers` says. A
  String goes out as it stands, as `text/plain` unless `headers` say otherwise.
- `respond_with_delay(ms, status, body, headers)`: a delay at or past the client's
  request timeout times the request out at once, without waiting.
- `respond_with_timeout`.

`MockHttpClient` also carries `connection_attempts`, `captured_requests`,
`await_connection_attempt(timeout:)`, `await_request(timeout:)` and `reset`. Its
handlers can be reassigned. A request that no handler answers waits up to five seconds
to be collected by an await, then fails.

## Deviations

Gate a test with RSpec metadata, and record why in [deviations.md](deviations.md):

```ruby
# UTS: rest/unit/RSA7b/client-id-from-token-details-0
it 'RSA7b - clientId from TokenDetails', deviation: 'auth.client_id ignores the token' do
  # ... the spec-correct test ...
end
```

| Pattern | Use for |
|---|---|
| `deviation: '<reason>'` | The SDK gets it wrong and should be fixed. The spec-correct test is skipped unless `RUN_DEVIATIONS` is set |
| An adapted assertion with a `# DEVIATION:` comment | The SDK's behaviour differs from the spec but is stable, or intended. The test asserts what the SDK does |
| `spec_error: '<reason>'` | The specification itself is wrong. The test is derived faithfully and skipped unless `RUN_DEVIATIONS` is set |
| `not_applicable: '<reason>'` | The spec point doesn't apply to ably-ruby, such as an optional feature it deliberately omits. Always skipped, even with `RUN_DEVIATIONS` |
| `skip '<reason>'` inside the test | The harness can't express the test yet |

## The integration tier

Integration tests run against the sandbox. Nothing there is served from a mock.

- `sandbox` is the specifications' `app_config`. It's provisioned on first use from
  ably-common's `test-resources/test-app-setup.json` and deleted when the run ends.
- `sandbox.key(i)` is `app_config.keys[i]`, with `key_str`, `key_name`, `key_secret` and
  `capability`. `sandbox.key_str` is the full-access key, and `sandbox.app_id` is the
  app's ID.
- `sandbox_rest_client(key, **options)` builds a client against the sandbox. To use
  another credential, leave `key` out and pass `token:`, `auth_callback:` or `auth_url:`.
  `ABLY_ENDPOINT` overrides the endpoint.
- `poll_until(description, interval: 0.5, timeout: 10) { ... }` and
  `poll_until_success(...) { ... }` are the specifications' wall-clock polls.
- `random_id` gives a unique suffix for channel names and client IDs.
- A specification with a `## Protocol Variants` section wraps its tests in
  `with_protocol_variants do ... end` and passes `use_binary_protocol:` to each
  client it builds.

Three specifications, `presence`, `batch_presence` and `revoke_tokens`, need a realtime
client. They use `sandbox_realtime_client` (see [Helpers](#helpers)), whose calls block
until they finish, so an `AWAIT` is a plain call.

### Proxy tests

The tests under `proxy/` reach the sandbox through
[ably/uts-proxy](https://github.com/ably/uts-proxy), which injects faults: it refuses
connections, replaces or suppresses frames, and answers HTTP requests itself
(`uts/docs/proxy.md`). `helpers/proxy.rb` downloads the pinned release (v0.3.0) into
`~/.cache/uts-proxy/` the first time, checks it against the release's checksums, and
starts it on a free port. It stops the proxy when the run ends.

- `create_proxy_session(rules: [...])` is the specifications' `create_proxy_session`. Its
  rules are the specifications' JSON, as Hashes with string keys. The session has
  `add_rules`, `trigger_action`, `get_log` and `proxy_port`, and is closed after the test.
- `proxy_realtime_client(session, **options)` and `proxy_rest_client(session, **options)`
  build a client through the session, with the options every proxy specification gives:
  `endpoint: 'localhost'`, the session's port, `tls: false`, JSON and no auto-connect.
- `jwt_auth_callback(key = sandbox.key(0), client_id: nil, calls: nil)` is the
  specifications' JWT `authCallback`. A client on the proxy can't use the key: the proxy
  speaks plain HTTP, and RSA1 and RSC18 refuse Basic Auth without TLS (40103). Where a
  specification gives `key:`, the test uses this callback instead, with a `# NOTE:`.
- Each proxy example may run for 120 seconds (`UTS::Proxy::EXAMPLE_TIMEOUT`), since the
  specifications allow up to 30 seconds for a single reconnection.

Two environment variables change where the proxy comes from: `UTS_PROXY_LOCAL_PATH` runs
a locally built binary instead of the release, and `UTS_PROXY_CONTROL_URL` uses a proxy
that's already running, such as `http://localhost:9100`.

Don't define constants inside an `RSpec.describe` block: they become top-level
constants and leak between files. Use methods or locals instead.

## The realtime tier

The realtime tests run against the threaded 3.0 client set out in the
[public API proposal](https://claude.ai/artifact/6G6p4sAxdqPW14h5z2mey6). Every call
that waits on the network blocks and returns its result or raises; listeners run on the
client's dispatch thread. `realtime/unit/connection/auto_connect_spec.rb` is the
reference translation.

Each realtime example fails if it runs for more than 20 seconds
(`UTS::Realtime::EXAMPLE_TIMEOUT`), so a blocking call the client never completes fails
its test rather than hanging the suite.

The realtime tests are derived from ably/specification at `96c5bbfe`. To re-derive, diff
`uts/realtime` from that commit, as for the REST tests. `deviations.md` records the
specification errors found while translating.

### Seams the client provides

The tests reach the client through three private seams. None is public API.

**The transport seam.** The `:transport_factory` client option replaces the WebSocket
layer. For each connection attempt the client's IO thread calls
`transport_factory.connect(url, listener)`, which returns at once. The URL is the full
`wss://` URL with its query string; its `format` parameter (`json` or `msgpack`) sets the
encoding. The outcome reaches `listener`:

| Listener method | Meaning |
|---|---|
| `on_open(transport)` | The connection opened. `transport.send_frame(data, binary:)` sends a frame; `transport.close(code, reason)` closes it |
| `on_frame(data, binary)` | A data frame from the server: a JSON String, or msgpack bytes when `binary` |
| `on_ping` | A WebSocket ping frame from the server (RTN23b) |
| `on_close(code, reason)` | The connection closed, from either end |
| `on_error(error)` | The attempt failed: `Errno::ECONNREFUSED`, or `SocketError` for DNS. A timed-out attempt reports nothing: the client's own timer ends it |

Listener methods may be called on any thread, including the IO thread from inside
`connect`, `send_frame` or `close`. They only hand the event to the IO thread's queue,
and events keep the order they were reported in.

**The clock seam.** The `:clock` client option supplies monotonic time and every timer:
retries, heartbeats, connectionStateTtl, request timeouts, and the `timeout:` of a
blocking call. `clock.monotonic_ms` is the time in milliseconds;
`clock.schedule(delay_ms) { ... }` returns a timer with `cancel`, and its block runs on
another thread, so it only hands work to the IO thread. Wall-clock readings (token
expiry, timestamps) stay `Time.now`. Nothing in the client waits on wall-clock time.

**Draining.** `client.wait_until_idle(timeout:)` (private) returns once the command
queue, the IO thread and the dispatch queue are all idle. An IO thread waiting only on a
timer or on the transport counts as idle.

### Helpers

[helpers/mock_websocket.rb](helpers/mock_websocket.rb) implements
`uts/realtime/unit/helpers/mock_websocket.md` on the transport seam. Like the real
service, and unlike the specification's mock, it answers the client's CLOSE with CLOSED
unless the test's handler replies itself or the mock is built with `answer_close: false`:
many specifications close the client and wait for CLOSED with a mock that never answers.
[helpers/mock_vcdiff.rb](helpers/mock_vcdiff.rb) implements
`uts/realtime/unit/helpers/mock_vcdiff.md`.
[helpers/fake_clock.rb](helpers/fake_clock.rb) is the clock: real until
`enable_fake_timers`, then still except inside `advance_time`.
[helpers/realtime.rb](helpers/realtime.rb) builds clients and waits on them.

- `realtime_client(mock_ws, mock_http: nil, **options)` builds a client on the mock
  WebSocket, the test's clock and, if given, a `UTS::MockHttpClient` for HTTP (authUrl,
  REST-style calls, the connectivity check). Without a credential it uses
  `'appId.keyId:keySecret'`. `auto_connect` keeps the library default (true). A unit
  test never reaches the network: without `mock_ws` connection attempts go unanswered,
  and without `mock_http` the connectivity check finds the internet up and every other
  HTTP connection is refused (`offline_mock_http`).
- `process_pending_events` drains every client the test built.
- `await_state(target, *states)` waits until `target.state` is one of `states`,
  draining as it goes. `await_condition(description) { ... }` waits for any condition.
  Both fail the test after 5 seconds.
- `advance_time(ms)` fires each timer that falls due, in order, each at its own due
  time, and drains every client before and after each.
- `close_client(client)` closes and waits for CLOSED (or FAILED).
- `await_state_change(changes, state)` waits on `record_state_changes` output, for a
  state the client passes straight through (the DISCONNECTED before an immediate
  reconnect), which `await_state` can miss.
- `await_blocked(thread)` waits until an `in_background` call has blocked again.
  `in_background` itself returns only once its thread has blocked or finished, so a
  blocking call has always handed its command to the client before the test answers it,
  processes events or advances time.
- `attach_flags(*names)` builds a TR3 `flags` value: `attach_flags(:resumed, :has_presence)`.
- `record_state_changes(emitter)` returns an Array that collects every state change.
- `contain_in_order(*items)` matches the specifications' `CONTAINS_IN_ORDER`.
- `connected_message(**overrides)`, `closed_message`, `disconnected_message`,
  `error_message(code, message)`, `heartbeat_message` and `ping_message(id)` are the
  mock's message templates. A mock connection's `respond_with_error` takes the
  message as a Hash or as keywords.
- `sandbox_realtime_client(key, **options)` is the integration tier's client.

Each test's clients are closed and their threads stopped when it ends.

### Mapping realtime pseudocode to Ruby

| Pseudocode | Ruby |
|---|---|
| `MockWebSocket(onConnectionAttempt: ..., onMessageFromClient: ...)` | `UTS::MockWebSocket.new(on_connection_attempt: ->(conn) { ... }, on_message_from_client: ->(msg) { ... })`. A handler may refer to `mock_ws` itself |
| `install_mock(mock_ws)` + `Realtime(options: ClientOptions(...))` | `client = realtime_client(mock_ws, ...)`. Add `mock_http:` when the test also has a `MockHttpClient` |
| `ProtocolMessage(action: ATTACHED, channel: name, ...)` sent to the client | a Hash: `{ action: :attached, channel: name }`. Field names are snake_case (`connection_details`, `msg_serial`, `channel_serial`, `status_code`); the mock writes them as wire camelCase. `data` and `extras` go as written |
| `CONNECTED_MESSAGE`, `CLOSED_MESSAGE`, `ERROR_MESSAGE(c, m)`... | `connected_message`, `closed_message`, `error_message(c, m)`, with overrides: `connected_message(connection_id: 'x', connection_details: { max_idle_interval: 5000 })` |
| `msg.action == ATTACH` on a message from the client | `msg.action == :attach`. Fields read in snake_case: `msg.channel`, `msg.msg_serial`, `msg.messages[0].name`, `msg.flags`. An absent field reads nil; `msg['rawName']` and `msg.to_h` read the wire form |
| `conn.url.query_params["key"]` | the same. `mock_ws.connection_attempts` lists every attempt |
| `mock_ws.events.filter(e => e.type == CLIENT_CLOSE)` | `mock_ws.events.select { \|e\| e.type == :client_close }` |
| `ConnectionState.connected`, `ChannelState.attached`, `ConnectionEvent.update` | `:connected`, `:attached`, `:update`. A state compares equal to its symbol |
| `AWAIT_STATE x.state == S` (`OR T`) | `await_state(x, :s)` (`await_state(x, :s, :t)`) |
| `AWAIT_STATE` on anything else, `AWAIT condition` | `await_condition('what') { condition }` |
| `AWAIT client.op()` | `client.op`: the call blocks until it has a result |
| `AWAIT client.op() FAILS WITH error` | `expect { client.op }.to raise_error(Ably::Exceptions::BaseAblyException) { \|error\| ... }`. Assert on `code` and `status`, not on the subclass, unless the specification names one |
| `future = client.op()`, not awaited, completed later | `future = in_background { client.op }`; later `future.value`, or `expect { future.value }.to raise_error(...)` |
| `client.connect()`, not awaited | `in_background { client.connect }`: `connect` blocks until CONNECTED, and raises if the connection fails |
| `client.close()`, not awaited | `in_background { client.close }` |
| `CLOSE_CLIENT(client)` | `close_client(client)` |
| `process_pending_events()` | `process_pending_events` |
| `WAIT(ms)`, a real delay | `process_pending_events`, with a `# NOTE:` saying so |
| `enable_fake_timers()` / `ADVANCE_TIME(ms)` | `enable_fake_timers` / `advance_time(ms)`. Advancing is in milliseconds |
| `client.connection.on((change) => ...)`, `.on(STATE, ...)`, `.once(...)` | `client.connection.on { \|change\| ... }`, `.on(:connected) { ... }`, `.once(...) { ... }`. Listeners run on the dispatch thread; read what they record after `await_state` or `process_pending_events` |
| `change.current`, `change.previous`, `change.event`, `change.reason`, `change.retryIn`, `change.resumed` | the same names in snake_case. `retry_in` is in seconds, as Ruby durations are (see below) |
| `ASSERT list CONTAINS_IN_ORDER [a, b]` | `expect(list).to contain_in_order(:a, :b)` |
| `error.code`, `error.statusCode` on a raised error / on an ErrorInfo (`errorReason`, `change.reason`) | `error.code`, `error.status` / `error_info.code`, `error_info.status_code` |
| Durations in options (`realtimeRequestTimeout: 2000`, `disconnectedRetryTimeout`, `suspendedRetryTimeout`, `channelRetryTimeout`, `httpRequestTimeout`) | seconds, as every ably-ruby duration option is: `realtime_request_timeout: 2` |
| `channel.subscribe((msg) => ...)`, `subscribe("name", ...)` | `channel.subscribe { \|msg\| ... }`, `channel.subscribe('name') { ... }`. It returns an `Ably::Subscription` and blocks until attached unless `attach_on_subscribe: false`; when the test answers the ATTACH itself, subscribe in the background |
| `channel.presence.enter(data)`, `enterClient(id, data)`, `get()`, `get(waitForSync: false)` | `enter(data)`, `enter_client(id, data)`, `get`, `get(wait_for_sync: false)`. All block except `get(wait_for_sync: false)` |
| Other camelCase API names | snake_case, keeping 2.x's name where it already has one (`connection.create_recovery_key`, `channels.release`); `?` on a boolean query |
