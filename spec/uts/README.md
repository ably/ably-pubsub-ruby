# Universal Test Specifications

Tests here are derived from the pseudocode specifications in the
[ably/specification](https://github.com/ably/specification) repository under `uts/`.
They are mechanical translations: each names the spec point it covers and carries a
`# UTS: <id>` comment with the Test ID of the specification it came from.

Read `uts/docs/writing-derived-tests.md` in the specification repository before adding
or changing tests here, and `uts/docs/integration-testing.md` for the integration tier.
Record anything that departs from a specification in [deviations.md](deviations.md).

The tests are derived from ably/specification at `33505500`. To re-derive, diff
`uts/rest` from that commit to the new one, update the affected tests, and record the
new commit here and at the top of [deviations.md](deviations.md).

The derived tests don't depend on `spec/spec_helper.rb`. They load
[uts_helper.rb](uts_helper.rb) instead, which brings in none of EventMachine, WebMock
or the legacy support files.

## Layout

A specification at `uts/<tier>/<path>/<name>.md` becomes
`spec/uts/<tier>/<path>/<name>_spec.rb`. For example,
`uts/rest/unit/auth/token_renewal.md` becomes
`spec/uts/rest/unit/auth/token_renewal_spec.rb`.

```
helpers/            the infrastructure the specifications assume, and tests of it
rest/unit/          uts/rest/unit: every request is served by a mock, no network
rest/integration/   uts/rest/integration: runs against the Ably sandbox
```

## Running

```
bundle exec rspec spec/uts/rest/unit spec/uts/helpers   # offline
bundle exec rspec spec/uts/rest/integration             # needs network access
bundle exec rspec spec/uts                              # everything
```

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
client. Their spec files drive the current EventMachine client on a background thread,
using helpers private to each file. Those helpers go when the realtime client is
replaced.

`uts/rest/integration/proxy` needs [ably/uts-proxy](https://github.com/ably/uts-proxy).
It isn't derived yet.

Don't define constants inside an `RSpec.describe` block: they become top-level
constants and leak between files. Use methods or locals instead.
