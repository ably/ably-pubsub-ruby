# Deviations

This file lists where the derived tests depart from the Universal Test Specifications,
and why. Entries are grouped by root cause, not by test, so one entry can cover several
tests. The four headings are the ones `uts/docs/writing-derived-tests.md` asks for.
They appear in that order, even when a section has no entries. A `## Not applicable`
section and a `## Candidate issues` list follow them.

The REST tests are derived from ably/specification at `33505500` (main on 15 December
2026), and the realtime tests at `96c5bbfe` (main on 16 December 2026). The proxy tests of
both tiers (`*/integration/proxy`) are derived at `96c5bbfe` too.

**The realtime tier runs against the threaded 3.0 client.** The tests were derived before the
client existed and the client was then written to pass them, siding with the specification
wherever it and 2.x differ. 567 realtime Test IDs in all, 31 of them proxy tests, every one
derived. The realtime entries below are UTS Spec Errors (each checked against features.md at
`96c5bbfe`), harness and sandbox gaps, and not-applicable points. The only realtime Failing Test shares its cause
with a REST one (RSC1b, under Auth); there are no realtime Adapted Tests.

**Realtime counts.** Unit tier: 493 examples, 31 pending: 23 gated `spec_error:`, 1 gated
`deviation:`, 5 `not_applicable:` and 2 harness `skip`s. Four of the `not_applicable:` tests
(RTN20) would also reach a harness `skip` if they ran.
Integration tier: 102 examples, 31 of them proxy tests (the protocol-dependent ones run for
both JSON and msgpack; the proxy tests run on JSON only), 16 pending: 4 gated `spec_error:`,
8 harness `skip`s (no real vcdiff decoder) and 4 that skip where the sandbox delivers a
patch as an update. Every proxy test runs. Every gated realtime test fails under
`RUN_DEVIATIONS=1`; `not_applicable:` tests stay skipped.

Test names below are UTS Test IDs (`rest/unit/...` or `rest/integration/...`, prefix
dropped where the tier is clear), with the spec file under `spec/uts/rest/` that holds them.
A test tagged `deviation:` holds the spec-correct assertion for behaviour the SDK gets
wrong; one tagged `spec_error:` is derived from a specification that is itself wrong. Both
are skipped unless `RUN_DEVIATIONS` is set. "Adapted" means the test asserts ably-ruby's
behaviour instead, with a `# DEVIATION:` comment at the site.

**Counts.** Unit tier: 530 examples (11 of them harness tests), 136 gated and 15 not
applicable; all 136 gated tests fail under `RUN_DEVIATIONS=1`. Integration tier: 130
examples, 8 of them proxy tests, 17 pending: 15 gated and 2 `skip` (the two `push_channels`
tests). 607 Test IDs in all, 8 of them proxy tests.

**Token auth and the server package.** Every client the `ably-pubsub-server` package builds
declares the server side, and Ably refuses a declared server on any token that isn't a JWT
carrying `x-ably-clientType: server` (401/40167). The specifications don't allow for this,
so the integration tests' JWTs carry the claim. See
[the UTS Spec Errors entry](#token-auth-tests-assume-a-client-that-doesnt-declare-the-server-side).

**Choices that need a maintainer's decision:**

- `RSA10k/authorize-query-time-0` passes ungated only because `Auth#authorize` keeps the
  constructor key, which contradicts RSA10j. See UTS Spec Errors.
- Whether a clientId learned from a token should be immutable, and whether an authUrl
  `TokenDetails` without `issued` is an SDK bug or a fixture fault. See Failing Tests, Auth.
- `PushChannel`/`LocalDevice` (RSH7, RSH8) are gated as unimplemented but could be
  reclassified as not applicable to a server library.

## UTS Spec Errors

### Token-auth tests assume a client that doesn't declare the server side

- **Raised as:** ably/specification#617.
- **Spec points:** RSL1m4 (`integration/publish.md`), RSA8 (`integration/auth.md`), the
  realtime setup of RSA17g/RSA17c (`integration/revoke_tokens.md`), and in the proxy tests
  RSL1k4 (`integration/proxy/rest_fallback.md`), RSC10 (`realtime/integration/proxy/rest_faults.md`),
  RTN14b (`realtime/integration/proxy/connection_open_failures.md`) and RTN15h1
  (`realtime/integration/proxy/connection_resume.md`).
- **UTS says:** a client on an Ably Token from `requestToken()`, or on a JWT with no client-type
  claim, publishes, reads and connects like any other.
- **What's wrong:** every client here comes from `Ably::PubSub::Server.create_http_client` /
  `create_realtime_client`, which add `ably-pubsub-server` to `Ably-Agent`. Ably refuses a
  declared server on any token without the `x-ably-clientType: server` claim with 401/40167
  ("a connection or request may only declare itself as a server via a signed
  x-ably-clientType token claim"). That is documented behaviour
  ([server clients and token auth](https://ably.com/docs/auth/token#server-token-auth)). An
  Ably Token can't carry the claim. Measured on 2026-12-15: publish, `history` and `stats`
  are refused; channel status (`GET /channels/<name>`) and `time` are not, so the
  channel-status token tests pass whether or not the claim is present.
- **Tests:** each JWT in `integration/auth_spec.rb` and `integration/revoke_tokens_spec.rb`
  carries the claim (`generate_jwt(client_type: UTS::SDK_CLIENT_TYPE)`).
  `RSL1m4/clientid-mismatch-rejected-0` (`integration/publish_spec.rb`) and the realtime
  setup of `RSA17g/revoke-token-prevents-use-0` and `RSA17c/mixed-success-failure-0` use a
  JWT carrying the same clientId and the claim in place of the `requestToken()` token. Each
  site carries a `# UTS SPEC ERROR:` comment. RSL1m4 and `RSA8/capability-restriction-4` now
  pass, getting 40012 and 40160 as specified; the RSA17 realtime connection succeeds, and
  those two stay gated as unimplemented. `RSA8/token-auth-native-1` and
  `RSA8/auth-callback-token-request-2` keep their Ably Tokens and pass only on channel status.
- **Proxy tests:** `rest/proxy/RSL1k4/idempotent-retry-dedup-0`,
  `realtime/proxy/RSC10/token-renewal-on-401-0` and
  `realtime/proxy/RTN14b/token-error-renew-reconnect-0` get their token from an inner client's
  `requestToken()`. Each uses `jwt_auth_callback` instead, which signs a JWT carrying the
  claim; the tests are about renewal and retries, not the token request.
  `realtime/proxy/RTN15h1/token-error-nonrenewable-failed-0` connects on a bare `token:` from
  `requestToken()`; it gets a bare JWT with the claim, so the client still has no means to
  renew it. Each site carries a `# NOTE:`, and all four pass. `realtime/proxy/RSC15m/http-503-no-fallback-0`
  and the `/time` tests in `rest_fallback_spec.rb` keep `requestToken()`: their token never
  reaches the sandbox.
- **SDK follow-ups (not test failures):** the SDK can't issue a token its own server clients
  accept (`request_token` and `create_token_request` make Ably Tokens, and there's no JWT
  helper); a server client on token auth is built without warning and fails on first use;
  and `UPDATING.md` offers `create_http_client(token: 'token')` with no caveat.

### Proxy tests give the client `key:` over a connection without TLS (not gated)

- **Raised as:** ably/specification#624.
- **Spec points:** RSA1, RSC18; the tests are RTN14a, RTN14c, RTN14d and RTN14g
  (`realtime/integration/proxy/connection_open_failures.md`) and MPD4
  (`realtime/integration/proxy/message_patch_decoding.md`). `uts/docs/proxy.md` gives the
  same options to every proxy test.
- **UTS says:** the client under test has `key: api_key` and `tls: false`, since the proxy
  speaks plain HTTP and WebSocket to the client.
- **features.md says:** RSA1: "Any attempt to use Basic Auth over HTTP without TLS will result
  in an error"; RSC18: "Basic Auth over HTTP will result in an error as private keys cannot be
  submitted over an insecure connection". ably-ruby fails the connection with 40103/401 before
  opening it, so the tests can't run as written. Most proxy tests already use an
  `authCallback`, and `rest_faults.md` says why.
- **Tests:** all five use `jwt_auth_callback` in place of the key, with a `# NOTE:` at the site,
  and pass. None of them is about authentication, and none asserts on the `key` query param.

### Proxy tests: waits that can return early, and a placeholder uts-proxy lacks (not gated)

All of these pass as derived; each site carries a `# NOTE:`. The first three are raised as
ably/specification#625.

- `realtime/proxy/RTL13a/unsolicited-detach-reattach-0` (`channel_faults_spec.rb`): after
  injecting DETACHED the UTS waits for `channel.state == attached`, but the channel is still
  ATTACHED when the wait starts, so it returns at once. The test first waits for the recorded
  ATTACHING then ATTACHED (RTL13a), then for the state.
- `realtime/proxy/RTN16d/recovery-preserves-connid-0` (`connection_resume_spec.rb`): after
  forcing the first transport closed, the UTS closes client 1 "without allowing it to
  reconnect", but RTN15a reconnects at once. It passes because the close arrives while the
  new transport is still opening, and an unopened attempt is abandoned without a CLOSE. If
  that transport won, the client would send CLOSE (RTN12f) and the server would discard the
  connection the test then recovers. A `refuse_connection` rule on the second `ws_connect`
  would make it deterministic.
- `realtime/proxy/RTN19a/unacked-resent-on-resume-0` (`connection_resume_spec.rb`): the
  `AWAIT_STATE connected` right after `trigger_action(close)` can return before the client
  has seen the close. The later wait for the publish to complete covers it.
- `realtime/proxy/RTN14h/resume-after-ttl-expiry-0` (`connection_resume_spec.rb`): the rule
  replaces CONNECTED with `connectionKey: "__PASSTHROUGH__"`, which uts-proxy has no
  placeholder for (v0.3.0 and main send a `replace` message verbatim). The client's key is
  that literal string, so the resume after SUSPENDED fails as an invalid key rather than an
  expired one. The client-side RTN14h behaviour is still tested. Raised in
  ably/specification#552 and as item 6 of #561 (both open).

### RSA10j fixture answers the authUrl with a channel body

- **Raised as:** ably/specification#608.
- **Spec points:** RSA10j, RSA8e, RSA8c. Test: `RSA10j/authorize-supersedes-authoptions-key-0`
  (`unit/auth/authorize_spec.rb`).
- **UTS says:** the first `authorize(authOptions: {authUrl: "https://new-auth.example.com/token"})`
  must succeed. The mock answers every path except `/keys/.*/requestToken` with
  `{"channelId": "test"}`, including the authUrl's `/token`.
- **What's wrong:** RSA8c accepts a token string, a `TokenRequest` or a `TokenDetails` from
  an authUrl. `{"channelId":"test"}` is none of them. An SDK that treats any JSON as a
  TokenRequest and posts to `/keys/undefined/requestToken` would pass only by accident. The
  authUrl branch needs to return a TokenDetails.
- **SDK:** the first `authorize` raises `InvalidTokenRequest` ("Key name is missing").
- **Tests:** gated `spec_error:`. With the fixture fixed, ably-ruby would still fail the
  second step, because it keeps the constructor key ("`authorize()` keeps the constructor
  key", Failing Tests, Auth).

### RSA10k contradicts RSA10j in the same file (not gated)

- **Raised as:** ably/specification#575 (not by us).
- **Spec points:** RSA10k, RSA8e, RSA10j. Test: `RSA10k/authorize-query-time-0`
  (`unit/auth/authorize_spec.rb`).
- **UTS says:** a key-authenticated client calls `authorize(authOptions: {queryTime: true})`;
  the call must succeed and query `/time`.
- **What's wrong:** under RSA8e/RSA10j, which `RSA10j/authorize-supersedes-authoptions-key-0`
  asserts, that argument replaces the stored key, so a conforming client has nothing to
  sign the token request with. The test needs `key` in the same AuthOptions.
- **Tests:** translated as written, with a `# NOTE:`. It passes only because of the
  key-retention behaviour, and isn't gated because a gated test that passes isn't allowed.
  **Maintainer decision:** when ably-ruby stops keeping the key, gate it `spec_error:`.

### RSA15a requires the constructor to throw

- **Raised as:** ably/specification#610.
- **Spec points:** RSA15a, RSA15c, RSA7. Test: `RSA15a/token-clientid-must-match-0`
  (`unit/auth/client_id_spec.rb`).
- **UTS says:** `Rest(clientId: "my-client", tokenDetails: {clientId: "other-client"})`
  throws 40102 at construction.
- **features.md says:** RSA15c puts the REST error after "an auth request which uses a
  TokenDetails…", and gives no error code; 40102 comes from the UTS. The UTS's own RSA7
  test in the same file (`client_id.md`) notes that the timing "(constructor vs first use)
  may vary by implementation".
- **SDK:** construction doesn't raise ("Mismatched token clientId", Failing Tests, Auth).
- **Tests:** gated `spec_error:`. The REST behaviour is covered with open timing by
  `RSA7/clientid-mismatch-error-1` and `RSA15c/incompatible-clientid-error-0`, both gated
  `deviation:`.

### RSA16d asserts that `authorize()` switches a client to basic auth

- **Raised as:** ably/specification#609.
- **Spec points:** RSA16d, RSA10a, RSA10e. Test: `RSA16d/null-after-switch-to-basic-3`
  (`unit/auth/token_details_spec.rb`).
- **UTS says:** after `authorize(authOptions: {key, useTokenAuth: false})`, `tokenDetails`
  is null because the client now uses basic auth.
- **features.md says:** RSA10a: `authorize()` "ensures Token Auth is used for all future
  requests"; RSA10e: a key in the `authOptions` "should be used to obtain a new token". No
  reading of `authorize()` switches to basic auth.
- **SDK:** requests a token with the key, per RSA10e. The mock answers that request with
  channel status, so `current_token_details` is a junk TokenDetails, not nil.
- **Tests:** derived as written, gated `spec_error:`.

### TRS2 timestamps asserted as milliseconds where TRS2 says Time

- **Raised as:** ably/specification#611.
- **Spec points:** TRS2b, TRS2c. Tests: `TRS2/success-result-attributes-0`
  (`unit/auth/revoke_tokens_spec.rb`); `RSA17g/revoke-token-prevents-use-0` and
  `RSA17c/mixed-success-failure-0` (`integration/revoke_tokens_spec.rb`).
- **UTS says:** the unit test compares `issuedBefore`/`appliesAt` with millisecond integers;
  the integration tests assert `IS number`.
- **features.md says:** TRS2b and TRS2c type both as `Time`, which may be an idiomatic time
  type (features.md names Ruby's `Time`).
- **Tests:** compare against, or assert, `Time`, with a `# UTS SPEC ERROR:` comment. Every
  test in both files is gated anyway (unimplemented, Failing Tests).

### RSL1i size-limit fixture ignores the message name

- **Raised as:** ably/specification#612.
- **Spec points:** RSL1i, TM6a. Test: `RSL1i/message-size-limit-0` (`unit/channel/publish_spec.rb`).
- **UTS says:** publishing `name: "event"` with `"x" * size` as data passes at 1024 bytes
  under `maxMessageSize: 1024`.
- **features.md says:** TM6a counts `name` as well as `data` (and `clientId`, `extras`), so
  that message is 1029 bytes and must be rejected. The fixture should shorten the data by
  the name's five bytes, or publish with no name.
- **Tests:** gated `spec_error:` and also `deviation:` (no 40009 code, Failing Tests,
  Channels and messages). Both gates skip it; it fails either way when run.

### Generated message ids asserted to be URL-safe base64

- **Raised as:** ably/specification#613.
- **Spec points:** RSL1k1, RSAN1c4. Tests: `RSL1k1/message-id-format-1`
  (`unit/channel/idempotency_spec.rb`); `RSAN1c4/idempotent-id-generated-0`
  (`unit/channel/annotations_spec.rb`).
- **UTS says:** the id's base matches `[A-Za-z0-9_-]+`.
- **features.md says:** RSL1k1 and RSAN1c4 require only "base64-encoding a sequence of at
  least 9 bytes", with no alphabet.
- **SDK:** message ids use `SecureRandom.base64(9)`, the standard alphabet, so roughly a
  third of them contain `+` or `/` and fail at random. Annotation ids use
  `SecureRandom.urlsafe_base64(9)`, which features.md equally allows.
- **Tests:** `message-id-format-1` gated `spec_error:`; it pins `SecureRandom.random_bytes`
  to bytes whose standard encoding is `++++…` so the failure is deterministic under
  `RUN_DEVIATIONS`. The RSAN1c4 test passes ungated, since annotation ids are URL-safe, and
  carries a NOTE.

### Single-message publish body asserted to be an array (not gated)

- **Raised as:** ably/specification#612.
- **Spec points:** RSL1a, RSL1b. Test: `RSL1a/publish-name-and-data-0` (`unit/channel/publish_spec.rb`).
- **UTS says:** `body IS List`, while the NOTE directly below it says SDKs MAY send a
  single message as an object or a one-element array. ably-ruby sends an object.
- **Tests:** every test in `publish_spec.rb` and `idempotency_spec.rb` that indexes a
  single-message body reads it through the shared `published_messages` helper that wraps an
  object in an array, per the note. Minor; the spec should drop the `IS List` assertion or
  the note. (`publish-name-and-data-0` is gated for the endpoint, Failing Tests.)

### RSC7d's Agent pattern rejects a hyphenated library name

- **Raised as:** ably/specification#614.
- **Spec points:** RSC7d, RSC7d1. Test: `RSC7d/ably-agent-header-format-0` (`unit/rest_client_spec.rb`).
- **UTS says:** `Ably-Agent` matches `ably-[a-z]+/[0-9]+\.[0-9]+\.[0-9]+`.
- **features.md says:** RSC7d1 asks only for space-separated `key[/value]` entries,
  including `<library name>/<library version>`, with no limit on key characters.
- **SDK:** sends `ably-pubsub-ruby/2.1.0 ruby/3.3.1 ably-pubsub-server`, which RSC7d1
  allows and the pattern rejects because of the hyphen. ably-python has the same fault
  (`ably-pubsub-python`). The pattern should be `ably-[a-z-]+/...`, or check for any
  `name/semver` entry.
- **Tests:** gated `spec_error:`.

### RSC18 tests the Basic Auth refusal through `time()`, which never uses Basic Auth

- **Raised as:** ably/specification#614.
- **Spec points:** RSC18, RSA1, RSC16. Test: `RSC18/basic-auth-over-http-rejected-1`
  (`unit/rest_client_spec.rb`).
- **UTS says:** a key client with `tls: false` calling `time()` gets an error mentioning
  "insecure" or "TLS", with no request sent.
- **features.md says:** RSA1 and RSC18: using Basic Auth over HTTP results in an error.
  Neither requires the constructor to fail. `time()` needs no auth (RSC16, and `time.md`'s
  own `no-auth-required-2`), so nothing obliges an error. The test should call an
  authenticated endpoint, such as `channels.get("x").history()`.
- **SDK:** sends `/time` over HTTP with no `Authorization` header, so the key never goes
  out, and raises `InsecureRequest` ("Cannot use Basic Auth over non-TLS connections",
  `Auth#ensure_api_key_sent_over_secure_connection`, auth.rb:599) on the first request
  that authenticates.
- **Tests:** gated `spec_error:`. The section's id-less "Additional Test" (token auth over
  HTTP allowed) sits in the same `it` after the failing assertion, so while the gate is on
  it doesn't run either.

### Spec points mislabelled in two type specs (not gated)

- **Raised as:** ably/specification#616.
- `message_types.md`, `TM2a/message-attributes-0`: labels name TM2b, data TM2c, clientId
  TM2d, connectionId TM2e, encoding TM2g, extras TM2h and serial TM2i. features.md has
  clientId TM2b, connectionId TM2c, data TM2d, encoding TM2e, name TM2g, extras TM2i,
  serial TM2r; TM2h is `connectionKey`.
- `paginated_result.md`: items is labelled TG1, hasNext/isLast TG2, next TG3, first TG4.
  features.md: TG1 is the type, items TG3, next TG4, first TG5, hasNext TG6, isLast TG7.
- **Tests:** `unit/types/message_types_spec.rb` TM2a-0 and `unit/types/paginated_result_spec.rb`
  TG1-0 carry a `# UTS SPEC ERROR:` comment and pass.

### RSL4 fixture test loads a file ably-common doesn't have

- **Raised as:** ably/specification#615.
- **Spec point:** RSL4. Test: `RSL4/encoding-fixtures-ably-common-0` (`unit/encoding/message_encoding_spec.rb`).
- **UTS says:** load `encoding.json` with `input_data`, `expected_wire_data`,
  `expected_encoding` and `use_binary_protocol`. No such file exists in
  ably-common/test-resources.
- **Tests:** drives `messages-encoding.json` (the file RSL6a1 names; same payloads with
  JSON-protocol wire data and encoding) in the encode direction (`expectedValue` or
  `expectedHexValue` in, `data`/`encoding` asserted on the wire) on the JSON protocol, with
  a `# UTS SPEC ERROR:` comment. Gated anyway, by the Base64 line-break deviation.

### A section with no Test ID

Raised as ably/specification#615. `message_encoding.md` "RSL4 - Empty object encoding" has
no Test ID, so it isn't derived.

### TG4's last-page test accepts an empty page (not gated)

- **Raised as:** ably/specification#616.
- **Spec point:** TG4. Test: `TG/next-on-last-page-3` (`unit/types/paginated_result_spec.rb`).
- **UTS says:** `next()` on the last page may return null or an empty page (or throw).
- **features.md says:** TG4: "If there are no further pages, then `null` is returned".
- **Tests:** derived as written. ably-ruby's `next` returns nil there, so it passes either way.

### Realtime: the client is asserted DISCONNECTED while the mock lets it reconnect

- **Spec points:** RTN15a, RTN15h3, RTL3d.
- **UTS says:** after `simulate_disconnect()` (or a closed transport), with a mock that
  still accepts connections, the client is DISCONNECTED and nothing else happens: no
  channel state change, no DETACH sent, no reattach, no attempt reaching a swapped handler.
- **features.md says:** RTN15a/RTN15h3 reconnect at once after a CONNECTED transport
  closes, and on CONNECTED RTL3d reattaches ATTACHED and SUSPENDED channels. The assertion
  can only hold if it reads state before that reconnect, which no test can arrange.
- **Tests:** `unit/RTL3e/disconnected-attached-noop-0` (`unit/channels/channel_connection_state_spec.rb`),
  `unit/RTL5l/detach-attached-when-disconnected-1` (`unit/channels/channel_detach_spec.rb`),
  `unit/RTL13c/retry-cancelled-disconnected-0` (`unit/channels/channel_server_initiated_detach_spec.rb`),
  `unit/RTN17i/prefer-primary-domain-0` (`unit/connection/fallback_hosts_spec.rb`). Gated `spec_error:`.
  `unit/RTL6c2/queued-when-disconnected-1` has the same cause but is a harness `skip` (below).
- **Raised as:** ably/specification#579
  (RTL3e-0, RTL5l-1, RTL13c-0) and ably/specification#574
  (RTN17i-0).

### Realtime: the setup can never reach the state the test waits for

- `unit/RTN14f/suspended-retries-indefinitely-0` (`unit/connection/connection_open_failures_spec.rb`):
  awaits SUSPENDED but never advances past the 120 s connectionStateTtl (RTN14e), and the
  third attempt succeeds.
- `unit/RTN16g3/recovery-key-null-inactive-0` (`unit/connection/connection_recovery_spec.rb`):
  the second mock's handler tests a counter only the first mock increments, so every
  attempt succeeds.
- `unit/RTN25/error-reason-cleared-on-connect-4` (`unit/connection/error_reason_spec.rb`):
  no `fallbackHosts: []`, so after the refused first attempt RTN17f/RTN17j send the second
  to a fallback host, which succeeds; the client is never DISCONNECTED. (Its null
  `errorReason` after reconnecting goes beyond RTN25, which names no point that clears it
  but RTN11d. 3.0 clears it on a CONNECTED without an error anyway, as ably-js does and as
  the proxy tests RTN15b-0 and RTN15h3-0 expect.)
- `unit/RTB1/suspended-channel-retry-delay-1` (`unit/connection/backoff_jitter_spec.rb`):
  triggers the reattach with a channel ERROR, which RTL14 makes FAILED; only DETACHED
  reattaches (RTL13a).
- `unit/RTP16c/presence-errors-other-states-0` (`unit/presence/realtime_presence_enter_spec.rb`):
  answers ATTACH with DETACHED while ATTACHING and asserts DETACHED; RTL13b says SUSPENDED.
- `unit/RTN14c/connection-timeout-0` and `unit/RTN14d/retry-recoverable-failure-0`
  (`unit/connection/connection_open_failures_spec.rb`): default options, so the timed-out or
  refused attempt goes straight on to a fallback host (RTN17f, RTN17j) and the client is
  never left DISCONNECTED as the tests expect. They need `fallbackHosts: []`, as
  ably/specification#573 proposes for RTN20b.
- `unit/RTB1/disconnected-retry-delay-0` (`unit/connection/backoff_jitter_spec.rb`):
  starts the cycle by dropping a CONNECTED transport, which reconnects at once (RTN15a, and
  `connection_failures`' `RTN15a/unexpected-transport-disconnect-0` waits for that
  DISCONNECTED) with no RTB1 delay, yet takes that DISCONNECTED as retry 1 and asserts its
  `retryIn` is 0.8–1.0 × `disconnectedRetryTimeout`.
- All gated `spec_error:`.
- **Raised as:** ably/specification#570 (RTN14f-0),
  ably/specification#621 (RTN16g3-0, RTN25-4,
  RTB1-1), ably/specification#592 (RTP16c-0).
  Not yet raised: RTN14c-0 and RTN14d-0 (candidate: extend
  ably/specification#573) and RTB1-0.

### Realtime: token renewal asserted for clients on basic auth

- **Spec points:** RSA4, RSA4a2, RTN14b, RTN15h.
- **UTS says:** a client built with only `key` counts `token_request_count == 2` ("initial +
  renewal") after a token error, or, in `RTN15h1`, ends with `errorReason.code == 40142`.
- **features.md says:** under RSA4 a key-only client uses basic auth and requests no initial
  token. RSA4a2: a client with no means to renew fails with 40171.
- **Tests:** `unit/RTN15h1/token-error-no-renew-0`, `unit/RTN15h2/token-error-renew-success-0`,
  `unit/RTN15c5/token-error-during-resume-0` (`unit/connection/connection_failures_spec.rb`),
  `unit/RTN14b/token-error-with-renewal-0` (`unit/connection/connection_open_failures_spec.rb`).
  Gated `spec_error:`.
- **Raised as:** ably/specification#507 (RTN15h1-0)
  and ably/specification#546 (RTN15h2-0,
  RTN15c5-0, RTN14b-0).

### Realtime: mocks used outside their interface

- `unit/RTN14b/token-renewal-fails-1` (`unit/connection/connection_open_failures_spec.rb`):
  calls `conn.send_to_client(ERROR)` without `respond_with_success()`; mock_websocket.md
  gives an unanswered PendingConnection no way to send, so the client never hears it.
- `unit/RTN17e/http-uses-same-fallback-0` (`unit/connection/fallback_hosts_spec.rb`): the mock
  HTTP client answers the connectivity check with `{}`, not "yes", so under RTN17j the
  client mustn't move on to a fallback host.
- Gated `spec_error:`. Not gated, handled with a `# NOTE:`: `RTN15h3` reads
  `mock_ws.events[1].url` (that event is a CONNECTION_SUCCESS); `RTN16f`/`RTN16j` filter on
  an undefined "ws_frame" event type; `RTL5l-1` calls `conn.respond_with_connected()` and
  assigns `mock_ws.active_connection`; `RTN17f` passes a String to `respond_with_error`.
- **Raised as:** ably/specification#546
  (RTN14b-1) and ably/specification#574 (RTN17e-0).

### Realtime: the ACK's `res` is an object, not an array

- **Spec point:** TR4s.
- **UTS says:** the ACK for a message operation sends `res: { "serials": [...] }`.
- **features.md says:** TR4s makes `res` an Array of PublishResult, as channel_publish.md's
  own ACKs (`res: [PublishResult(...)]`) are.
- **Tests:** `unit/RTL32d/ack-returns-result-0` (`unit/channels/channel_update_delete_message_spec.rb`)
  and `unit/RTL32b1/patch-message-action-0` (`unit/channels/channel_patch_message_spec.rb`)
  read the result; the other update, delete, append and patch tests send the same ACK
  without reading it. None is gated: ably-ruby reads a lone object as the first message's
  result, so all of them pass as written. Each carries a `# NOTE:`.
- **Raised as:** ably/specification#622.

### Realtime: a missing vcdiff plugin is asserted to fail the channel with 40019

- **Spec points:** PC3, RTL18.
- **UTS says:** with no vcdiff plugin, a delta message sends the channel to FAILED with 40019.
- **features.md says:** 40019 is defined only for a missing Objects plugin (RSL16b, RTL27b).
  A delta that can't be decoded takes the RTL18 recovery: log 40018, discard, reattach.
- **Tests:** `unit/PC3/no-plugin-fails-1` (`unit/channels/channel_delta_decoding_spec.rb`) and
  `integration/PC3/no-plugin-causes-failed-2` (`integration/delta_decoding_spec.rb`). Gated
  `spec_error:`.
- **Raised as:** ably/specification#581, which
  argues the opposite: that FAILED with 40019 is right and features.md should say so. If it
  lands that way these gates come off and the client must change.

### Realtime: auth assertions features.md doesn't support

- `unit/RSA4c3/callback-error-connected-stays-0` (`unit/auth/auth_callback_errors_spec.rb`):
  asserts `errorReason` stays null after a failed reauth while CONNECTED, citing RSA4c1 as
  removed (specification#466). features.md at `96c5bbfe` still has RSA4c1, which sets the
  80019 ErrorInfo as `errorReason`, and `RSA4c3/callback-error-stays-connected-0` in
  `connection_auth` asserts exactly that.
- `unit/RTC8c/authorize-disconnected-initiates-connection-0` (`unit/auth/realtime_authorize_spec.rb`):
  titled DISCONNECTED but starts from INITIALIZED, which RTC8c (DISCONNECTED, SUSPENDED,
  FAILED, CLOSED) doesn't cover. Not gated: ably-ruby connects from INITIALIZED too, so it
  passes; it and the integration `RTC8c/authorize-initiates-connection-0`, which has the
  same gap, carry a `# NOTE:`.
- `RSA4c3-0` is gated `spec_error:`.
- **Raised as:** ably/specification#466 (RSA4c3-0)
  and ably/specification#576 (RTC8c-0).

### Realtime: presence tests that need a client ID RTP15f forbids

- **Spec points:** RTP15f, RTP8j, RSA7c.
- `unit/RTP15c/enterclient-no-side-effects-0`: needs one client on which both `enter()` and
  `enterClient("other-user")` succeed. RSA7c refuses `"*"` in ClientOptions, RTP8j makes
  `enter()` fail with `"*"` or no client ID (the same file's
  `enter-wildcard-clientid-errors-1` asserts it), and a concrete client ID fails RTP15f.
- `unit/RTP17g/reentry-publishes-enter-with-data-0`: client ID `"admin"` calls
  `enterClient("alice")` and `enterClient("bob")`, which RTP15f requires to fail.
- Gated `spec_error:` (`unit/presence/realtime_presence_enter_spec.rb`,
  `unit/presence/realtime_presence_reentry_spec.rb`). Not gated: `RTP19/stale-sync-removes-from-residuals-4`
  expects a stale SYNC message to count as seen, where RTP2a discards stale messages
  "without taking any action"; 3.0 behaves as the test expects, as 2.x did.
- **Raised as:** ably/specification#507
  (RTP15c-0, RTP17g-0).

### Realtime: a presence map test asserts the value a newer message replaced

- **Spec point:** RTP2b2.
- **UTS says:** after putting msgSerial 5, then a stale 3, then a newer 7, the map holds
  `"first"` (msgSerial 5).
- **features.md says:** the newer message replaces the member (RTP2a, RTP2b2); the test's
  own next assertion expects `"newer"`. Both assertions come after all three puts.
- **Tests:** `unit/RTP2b2/newness-by-msgserial-index-0` (`unit/presence/presence_map_spec.rb`).
  Gated `spec_error:`.
- **Raised as:** ably/specification#591.

### Realtime: token requests from the server package (extends the first entry)

- `integration/RSA9a/token-request-server-accepted-0` and
  `integration/RSA9/token-request-with-clientid-0` (`integration/auth/token_request_spec.rb`)
  connect on a token from `createTokenRequest`. Verified against the sandbox with the 2.x
  client: the server package's realtime connection is refused 40167 on it. A JWT can't stand
  in, since the TokenRequest is what they test. Gated `spec_error:`. The realtime JWTs in
  `integration/auth_spec.rb` and `integration/auth/token_renewal_spec.rb` carry the claim, as
  the REST ones do.
- **Raised as:** ably/specification#617 covers
  the REST tests; extending it to these two is not yet posted.

## Failing Tests

### Unimplemented features

Each test is written against the API the spec describes, under an idiomatic Ruby name,
and gated `deviation:`. Under `RUN_DEVIATIONS` each fails with NoMethodError or NameError
unless noted.

#### Batch publish and batch presence

- **Spec points:** RSC22, RSC22c, RSC22d, BSP2, BPR2, BPF2; RSC24, BAR2, BGR2, BGF2.
- **Spec says:** `batchPresence(channels)` sends `GET /presence?channels=a,b` and returns a
  `BatchResult<BatchPresenceSuccessResult | BatchPresenceFailureResult>`.
  `batchPublish(spec | specs)` sends `POST /messages` and returns one or an array of
  `BatchResult<BatchPublishSuccessResult | BatchPublishFailureResult>`, applying RSL1k1 to
  each spec when `idempotentRestPublishing` is on.
- **SDK:** `Ably::PubSub::Http::Client` (`core/lib/ably/pubsub/http/client.rb`) has neither
  method, and there are no `BatchResult`/`Batch*Result` models.
- **API the tests assume:** `client.batch_presence(channels)` and
  `client.batch_publish(spec_hash | [spec_hash, ...])`, a spec being
  `{ channels: [...], messages: [Ably::Models::Message, ...] }`, returning
  `Ably::Models::BatchResult` (`success_count`, `failure_count`, `results`) with
  `BatchPresenceSuccessResult` (`channel`, `presence`), `BatchPresenceFailureResult` /
  `BatchPublishFailureResult` (`channel`, `error` as `Ably::Models::ErrorInfo`) and
  `BatchPublishSuccessResult` (`channel`, `message_id`, `serials`).
- **Tests:** all 14 in `unit/batch_presence_spec.rb`; all 28 in `unit/batch_publish_spec.rb`;
  all 3 in `integration/batch_presence_spec.rb` on both protocols. In the integration tests the realtime `enter_client` setup succeeds,
  then each fails at `batch_presence`.
- **Status:** open (unimplemented).

#### Token revocation

- **Spec points:** RSA17, RSA17b–g, BAR2, TRS2, TRF2.
- **Spec says:** `Auth#revokeTokens` POSTs `targets` (plus optional `issuedBefore` and
  `allowReauthMargin`) to `/keys/{keyName}/revokeTokens` and returns a `BatchResult` of
  success and failure results. A token-auth client must refuse locally with 40162/401.
- **SDK:** `Ably::Auth` has no such method; `TokenRevocationTargetSpecifier`,
  `TokenRevocationSuccessResult` and `TokenRevocationFailureResult` don't exist.
- **API the tests assume:** `client.auth.revoke_tokens([Ably::Models::TokenRevocationTargetSpecifier.new(type:, value:)], issued_before:, allow_reauth_margin:)`;
  the result has `success_count`, `failure_count` and `results`, each result `target`,
  `issued_before`, `applies_at` and `error`.
- **Tests:** all 17 in `unit/auth/revoke_tokens_spec.rb` and all 4 in
  `integration/revoke_tokens_spec.rb` (NameError). In `RSA17g/revoke-token-prevents-use-0`
  and `RSA17c/mixed-success-failure-0` the realtime connection on a JWT carrying the
  client-type claim succeeds first (see UTS Spec Errors).
- **Status:** open (unimplemented).

#### `PushChannel` and `LocalDevice`: the library doesn't receive push

- **Spec points:** RSH7, RSH7a–RSH7e (and RSH6a, RSH8 through them).
- **Spec says:** every `push_channels.md` test sets `client.device = LocalDevice(...)` and
  calls a `channel.push` method.
- **SDK:** no `LocalDevice` class and no `device=` setter. `Client#device` and every
  `PushChannel` method (`subscribe_device`, `subscribe_client_id`, `unsubscribe_device`,
  `unsubscribe_client_id`, `get_subscriptions`) raise `PushNotificationsNotSupported`
  (`core/lib/ably/pubsub/http/client.rb#device`,
  `core/lib/ably/pubsub/http/channel/push_channel.rb`).
- **Tests:** all 10 in `unit/push/push_channels_spec.rb`, using those Ruby names for
  `subscribeClient`, `unsubscribeClient` and `listSubscriptions`, and
  `Ably::Models::LocalDevice.new(id:, device_identity_token:, client_id:)`; NameError on
  `Ably::Models::LocalDevice`. The two integration tests are `skip`ped as their spec
  instructs (Mock Infrastructure Limitations).
- **Status:** deliberate. features.md scopes RSH7 and RSH8 to "platforms that support
  receiving push notifications", which a Ruby server library isn't. Gated as unimplemented;
  could reasonably be reclassified as not applicable.

#### `request()` has no version parameter

- **Spec points:** RSC19f, RSC19f1. Test: `RSC19f1/version-param-sets-header-0` (`unit/request_spec.rb`).
- **Spec says:** `request(method, path, version, params?, body?, headers?)`, and
  `X-Ably-Version` carries that `version`.
- **SDK:** `Client#request(method, path, params, body, headers, options)` has no version
  argument; every request carries `X-Ably-Version: 5` (`Ably::PROTOCOL_VERSION`, set in
  `Client#connection_options`). The test passes `version:` as a keyword, which lands in the
  ignored `options` Hash. The other `request.md` tests omit the spec's `version: 3`.
- **Status:** open (unimplemented).

#### No structured log events

- **Spec points:** TO3b, TO3c, TO3c2. Tests (`unit/logging_spec.rb`): `TO3b/log-level-changeable-0`,
  `TO3c/custom-handler-structured-events-0`, `TO3c2/context-contains-expected-keys-0`.
- **Spec says:** `logging.md` defines `LogHandler(level, message, context)` with fixed
  messages and a context map, expects an info-level event while a client is created or
  `time()` runs, and a debug event whose message contains "HTTP request" with `method`,
  `host` and `path` in its context.
- **SDK:** the log handler is the `:logger` option (RSC4), a Ruby `Logger` that gets a
  string and no context. For `time()` nothing is logged at info; at debug
  `Middleware::Logger` logs `=> URL: get https://main.realtime.ably.net/time, Headers: ...`,
  `=> Body:`, `<= Status:` and `<= Body:`.
- **Tests:** render the handler as a `::Logger` whose formatter records each event with an
  empty context, and map `verbose` to `:debug`. `RSC2/default-log-level-warn-0` and
  `RSC2b/log-level-none-suppresses-all-0` pass.
- **Status:** open (feature gap). features.md TO3b/TO3c leave the implementation to the
  platform ("likely to vary by platform") and say nothing about structured context, fixed
  messages or an info event on creation, so the UTS may be over-specifying. A spec review
  should decide whether the structured shape belongs in features.md.

#### No TokenParams type to convert to query params

- **Spec points:** TK1 and the UTS-only `toQueryParams`. Test: `TK/token-params-to-query-string-0`
  (`unit/types/token_types_spec.rb`).
- **SDK:** token params are a plain Hash with snake_case keys; nothing converts them to a
  query-parameter map. `params.to_query_params` fails with NoMethodError.
- **Status:** open, but features.md defines no `toQueryParams`, so the test may be better
  dropped from the UTS, or rewritten to observe the authUrl request, than fixed in the SDK.

### Auth

#### An authUrl or authCallback Hash without `issued` is read as a TokenRequest

- **Spec points:** RSA8c, RSA4, RSA4b.
- **Spec says:** a JSON authUrl response is a `TokenRequest` or a `TokenDetails`. The
  fixtures return `{"token": …, "expires": …}`.
- **SDK:** `Auth#convert_to_token_details` (`core/lib/ably/auth.rb`) treats a Hash as a
  `TokenDetails` only if it has `issued`. Anything else goes to `send_token_request` as a
  TokenRequest (posted to `/keys/.../requestToken`), which raises `InvalidTokenRequest`
  "Key name is missing". The same heuristic applies to an authCallback that returns a Hash.
- **Tests (`deviation:`):** `RSA8c/authurl-invoked-for-auth-0`, `authurl-post-method-1`,
  `authurl-custom-headers-2`, `authurl-query-params-3` (`unit/auth/auth_callback_spec.rb`);
  `RSA4/authurl-triggers-token-3` (`unit/auth/auth_scheme_spec.rb`);
  `RSA12b/clientid-sent-to-authurl-0` (`unit/auth/client_id_spec.rb`, which also fails on
  the next entry); `RSA4b/renewal-via-authurl-2` (`unit/auth/token_renewal_spec.rb`). With
  `issued` added to the fixture, the renewal flow passes as specified (checked with a
  throwaway probe).
- **Status:** open bug. ably-python had the same fault and now also accepts a `token` key
  (a TokenRequest never has one). ably-js uses the same `issued` heuristic, so a maintainer
  should decide whether the fix belongs in the SDK or the spec fixture.

#### Expiry is judged locally without a server time offset

- **Spec points:** RSA4b1, RSA4b, RSA4a2, RSA10k.
- **Spec says:** local expiry detection is optional (RSA4b1), and only once the client has
  queried the server time and persisted the offset (RSA10k), judging expiry by Ably time.
  Without an offset the client sends the token, and renews on the server's 4014x token error
  (RSA4b) or, with no means of renewal, reports 40171 (RSA4a2).
- **SDK:** `Auth#authorize_when_necessary` (`core/lib/ably/auth.rb`) checks
  `TokenDetails#expired?` against `Auth#current_time`, which is the local clock when no
  offset is held, and counts a token as expired 15 s early
  (`TokenDetails::TOKEN_EXPIRY_BUFFER`). So it renews before sending:
  `RSA4b/renewal-on-token-error-5` sees one history request with the fresh token, not the
  rejected expired one and then the fresh one. With no means of renewal
  (`RSA4a2/expired-token-no-renewal-0`) it tries to sign a token request without a key and
  raises `TokenRequestFailed` with no code, sending nothing.
- **Tests:** `RSA4a2/expired-token-no-renewal-0` (`unit/auth/auth_scheme_spec.rb`),
  `RSA4b/renewal-on-token-error-5` (`unit/auth/token_renewal_spec.rb`), and
  `RSA16c/updated-after-expiry-renewal-2` (`unit/auth/token_details_spec.rb`, which fails
  first on the clientId change below; its gate names both). `RSA4b1/preemptive-renewal-with-offset-0`
  passes: with an offset, ably-ruby judges expiry by Ably time.
- **Status:** open bug. Checking expiry locally only when an offset is held would fix all three.

#### TokenParams go to the authUrl in Ruby's own form

- **Spec points:** RSA8c1a, RSA8c1b, RSA7d, TK2a, TK2c.
- **Spec says:** TokenParams are merged into the authUrl query string or form body; the
  test expects `clientId=url-client-id`.
- **SDK:** `Auth#token_request_from_auth_url` merges the internal token-params Hash as it
  is: the query carries `client_id=url-client-id`, and a TTL goes in seconds (`ttl=7200`
  for 2 h), not milliseconds.
- **Tests:** `RSA12b/clientid-sent-to-authurl-0` (`deviation:`; fails on the previous entry
  first).
- **Status:** open bug.

#### A clientId learned from a token is treated as immutable

- **Spec points:** RSA7, RSA15, RSA15a, RSA16c, RSA12b.
- **Spec says:** `auth.clientId` and `tokenDetails` follow the new token after `authorize()`
  or a renewal. RSA15's matching rule and immutability apply only to a clientId set in
  ClientOptions. None is set in these tests, so a second token carrying `client-2` (or
  `client-v2`) after `client-1` (`client-v1`) should be accepted.
- **SDK:** raises `IncompatibleClientId` (40012/400), both from an explicit `authorize()`
  and inside automatic renewal.
- **Root cause:** `Auth#authorize_with_token` calls `Auth#token_client_id_allowed?`, which
  compares against `client_id`, set by `Auth#configure_client_id` from the first token; it
  raises there (auth.rb:715). `configure_client_id` enforces the same rule as a second
  line ("Client ID is immutable once configured"). Neither separates a configured clientId
  from one learned from a token. ably-python ported the same rule from this code.
- **Tests (`deviation:`):** `RSA7/clientid-updated-after-authorize-0`
  (`unit/auth/client_id_spec.rb`); `RSA16c/updated-after-authorize-1`,
  `updated-after-expiry-renewal-2`, `updated-after-40142-renewal-3`
  (`unit/auth/token_details_spec.rb`).
- **Status:** open bug; a maintainer may decide it's intended.

#### A token with no clientId is rejected when ClientOptions has a clientId

- **Spec points:** RSA15a, RSA12a, RSA7d. Case 3 of the UTS RSA7 table: options
  `client-a` with token clientId `null` succeeds.
- **Spec says:** only a non-wildcard token clientId has to match.
- **SDK:** `Auth#token_client_id_allowed?` compares `nil == client_id`, so
  `authorize_with_token` raises `IncompatibleClientId` (40012) after the authCallback
  returns a TokenDetails without `clientId`.
- **Tests (`deviation:`):** `RSA10b/authorize-explicit-params-0` (`unit/auth/authorize_spec.rb`);
  `RSA12a/clientid-passed-to-callback-0` (`unit/auth/client_id_spec.rb`).
- **Status:** open bug.

#### Mismatched token clientId: swallowed at construction, broken at first use, wrong code

- **Spec points:** RSA15a, RSA15c, RSA7.
- **Spec says:** a token clientId incompatible with ClientOptions' clientId gives an error
  (UTS: 40102; message mentions clientId or the mismatch).
- **SDK:**
  1. `Auth#initialize` rescues the `IncompatibleClientId` from `authorize_with_token` and
     only logs it.
  2. The first request goes through `token_auth_string` → `send_token_request(token_option)`
     with the `TokenDetails`, and fails with `NoMethodError` (`has_key?` on TokenDetails).
  3. The code would be 40012 (`INVALID_CLIENT_ID`), not 40102.
  4. `IncompatibleClientId#initialize` (`core/lib/ably/exceptions.rb`) passes `message`,
     not its `messages` argument, to `super`, so every `IncompatibleClientId` message is
     lost and reads as the class name.
- **Tests (`deviation:`):** `RSA7/clientid-mismatch-error-1`, `RSA15c/incompatible-clientid-error-0`
  (`unit/auth/client_id_spec.rb`).
- **Status:** open bug.

#### No credentials: ArgumentError without 40106

- **Spec point:** RSC1b.
- **Spec says:** an error with code 40106.
- **SDK:** `Auth#initialize` raises a plain `ArgumentError` ("key is missing. Either an API
  key, token, or token auth method must be provided") at construction, with no code.
- **Tests:** `RSC1b/no-auth-method-error-0` (`unit/auth/auth_scheme_spec.rb`), gated
  `deviation:` (the test allows construction or first use).
  `TO/conflicting-options-validation-1` case 3 (`unit/types/options_types_spec.rb`) is
  adapted to `raise_error(ArgumentError)` instead, so its other two cases keep running.
  The realtime client shares the check: `realtime/unit/RTC12/invalid-arguments-error-1`
  (`spec/uts/realtime/unit/client/realtime_client_spec.rb`) is gated `deviation:` too.
- **Status:** open bug.

#### `create_token_request` ignores defaultTokenParams

- **Spec point:** RSA9h (the UTS cites RSA5c/RSA6c).
- **Spec says:** when TokenParams are omitted, the configured defaults are used.
- **SDK:** `Auth#create_token_request` never reads `self.token_params`, where
  `default_token_params` goes; only `request_token` merges it. `default_token_params:
  {ttl: 1800}` or `{capability: …}` gives a TokenRequest without them.
- **Tests (`deviation:`):** `RSA5c/ttl-from-default-params-0`,
  `RSA6c/capability-from-default-params-0` (`unit/auth/token_request_params_spec.rb`).
- **Status:** open bug.

#### `current_token_details` keeps a rejected token when renewal fails

- **Spec point:** RSA16d. Test: `RSA16d/null-after-invalidation-2` (`unit/auth/token_details_spec.rb`).
- **Spec says:** `tokenDetails` is null "after a previous token has been determined to be
  invalid or expired".
- **SDK:** after a 40142 and a failed authCallback renewal, `current_token_details` still
  holds `first-token`.
- **Root cause:** `Ably::PubSub::Http::Client#reauthorize_on_authorization_failure` calls
  `auth.authorize`; when that raises, nothing clears `@current_token_details`.
- **Tests:** gated `deviation:`. **Status:** open bug.

#### A token error with no means of renewal is not reported as 40171

- **Spec point:** RSA4a2. Test: `RSA4a2/no-renewal-without-callback-0` (`unit/auth/token_renewal_spec.rb`).
- **Spec says:** for a token-only client, a 401 with code 40140–40149 is raised as 40171,
  without a retry.
- **SDK:** doesn't retry (correct), but re-raises the server's `TokenExpired` with 40142.
- **Root cause:** `Ably::PubSub::Http::Client#reauthorize_on_authorization_failure` does
  `raise e` when `auth.token_renewable?` is false.
- **Tests:** gated `deviation:`. **Status:** open bug.

#### `authorize()` keeps the constructor key when AuthOptions are passed

- **Spec points:** RSA8e, RSA10j.
- **Spec says:** a passed AuthOptions replaces the stored one wholesale, key included.
- **SDK:** `Auth#authorize` keeps `@key_name`/`@key_secret` unless the new AuthOptions
  carries a key; the code comment says "otherwise we need to retain the existing credentials".
- **Tests:** none gated on it. It would fail step 2 of `RSA10j/authorize-supersedes-authoptions-key-0`
  once that fixture is fixed, and it's the only reason `RSA10k/authorize-query-time-0`
  passes (UTS Spec Errors).
- **Status:** deliberate in code, but contradicts RSA10j. Maintainer decision.

### Channels and messages

#### Publish uses the legacy `/channels/<name>/publish` endpoint

- **Spec point:** RSL1b. Test: `RSL1a/publish-name-and-data-0` (`unit/channel/publish_spec.rb`).
- **Spec says:** `POST /channels/<name>/messages`, the documented REST publish endpoint.
- **SDK:** `Ably::PubSub::Http::Channel#publish` (`core/lib/ably/pubsub/http/channel.rb`)
  posts to `"#{base_path}/publish"`, as it has since 2013. The server still accepts it.
- **Tests:** gated `deviation:`. **Status:** open bug (undocumented endpoint).

#### Channel names are form-encoded in request paths

- **Spec points:** RSL2, RSL8. Tests: `RSL2/request-url-format-0` (`unit/channel/history_spec.rb`),
  `RSL8/status-special-chars-encoded-1` (`unit/channel/rest_channel_attributes_spec.rb`).
- **Spec says:** the name is encoded as `encodeURIComponent` does, so a space is `%20`.
- **SDK:** `Channel#base_path` uses `URI.encode_www_form_component`, which turns a space
  into `+`; in a path `+` is a literal plus, so channel `a b` is addressed as `a+b`. `:` and
  `/` are encoded correctly. The same helper encodes the serial in `send_message_action`,
  so a serial containing a space would be mis-addressed too (no UTS test has one).
- **Tests:** both gated `deviation:`. **Status:** open bug.

#### No error code on oversized publishes

- **Spec point:** RSL1i. Test: `RSL1i/message-size-limit-0` (`unit/channel/publish_spec.rb`).
- **Spec says:** error code 40009.
- **SDK:** `Channel#publish` raises `Ably::Exceptions::MaxMessageSizeExceeded.new(message)`
  with no status or code. The request is correctly not sent.
- **Tests:** gated `deviation:` alongside its `spec_error:` (UTS Spec Errors).
  **Status:** open bug.

#### ChannelMetrics lacks objectPublishers and objectSubscribers

- **Spec points:** CHM2g, CHM2h. Tests: `CHM2/parses-all-metrics-fields-0`,
  `CHM2/zero-and-missing-metrics-1` (`unit/channel/rest_channel_attributes_spec.rb`).
- **SDK:** `Ably::Models::ChannelMetrics` (`core/lib/ably/models/channel_metrics.rb`)
  defines only the CHM2a–f readers; `object_publishers` and `object_subscribers` raise
  NoMethodError. Every other ChannelDetails/ChannelStatus/ChannelOccupancy assertion in
  both tests passes before that point.
- **Tests:** both gated `deviation:`. **Status:** open bug (unimplemented fields).

### HTTP client and request

#### A CloudFront 4xx is not retried against a fallback host

- **Spec point:** RSC15l4. Tests: `RSC15l4/cloudfront-error-triggers-fallback-0` (`unit/fallback_spec.rb`)
  and `rest/proxy/RSC15l4/cloudfront-header-fallback-0` (`integration/proxy/rest_fallback_spec.rb`),
  where the proxy answers with a real 403 and `Server: CloudFront`.
- **Spec says:** a response with `Server: CloudFront` and status >= 400 qualifies for a
  fallback retry.
- **SDK:** ignores the `Server` header. `Middleware::Exceptions#on_complete` raises
  `ForbiddenRequest` for the 403, and `Client#send_request` retries only on `ServerError`
  and Faraday errors, so the 403 reaches the caller after one request.
- **Tests:** gated `deviation:`. **Status:** open bug.

#### An unsupported Content-Type on a 2xx has no statusCode or code

- **Spec points:** RSC8e, RSC8e2. Test: `RSC8e/unsupported-content-type-0` (`unit/rest_client_spec.rb`).
- **Spec says:** for a status below 400, `statusCode` 400 and `code` 40013, with a message
  holding the original status and the start of the body, base64-encoded.
- **SDK:** `Middleware::FailIfUnsupportedMimeType#on_complete` raises `InvalidResponseBody`
  with only "Content Type text/html is not supported by this client library"; status and
  code are nil. The 5xx case (RSC8e1) is correct: status 500 reaches the caller.
- **Tests:** gated `deviation:` (the gate also skips its passing 500 case).
  **Status:** open bug.

#### A caller's Authorization header replaces the configured auth in `request()`

- **Spec point:** RSC19b. Test: `RSC19b/cannot-override-auth-1` (`unit/request_spec.rb`).
- **Spec says:** `request()` "will unconditionally use the default authentication
  mechanism". The UTS section closes with "this behavior may vary by implementation",
  which contradicts "unconditionally"; features.md decides.
- **SDK:** `Client#send_request` sets `Authorization`, then copies the caller's `headers`
  over the request headers (client.rb:647), so `Authorization: Bearer malicious-token` is
  what goes out.
- **Tests:** gated `deviation:`. **Status:** open bug.

#### An error response from `request()` loses its headers

- **Spec points:** HP6, HP7, HP8. Test: `RSC19d/response-error-message-header-3` (`unit/request_spec.rb`).
- **Spec says:** HP7: `errorMessage` comes from the `X-Ably-Errormessage` response header.
- **SDK:** `Client#request` rescues the exception a 4xx/5xx raises and builds
  `HttpPaginatedResponse::ErrorResponse.new(e.status, e.code, e.message)`, discarding the
  real response and its headers. `error_code` and `error_message` are the exception's code
  and decorated message ("Unauthorized (status: 401, code: 40101) ..."), and `headers`
  (HP8) holds just those two synthetic entries. HP6's test
  (`RSC19d/response-error-code-header-2`) passes only because its header and body codes agree.
- **Tests:** gated `deviation:`. **Status:** open bug.

### Models and encoding

#### `PaginatedResult#next` and `#first` fail on a Link URL not starting with `./`

- **Spec points:** TG4, TG5 (UTS labels TG3, TG4), HP1, and through them RSP3, RSP4, RSC6a, RSC19d.
- **Spec says:** `next()`/`first()` fetch the page the `Link` header names. The fixtures
  give absolute paths, e.g. `</channels/test/messages?cursor=abc123>`,
  `</channels/x/presence?page=2>`, `</stats?start=...&limit=1>`.
- **SDK:** raises `ArgumentError: wrong number of arguments (given 0, expected 1)`;
  `has_next?` is true, so only `next`/`first` break, for `PaginatedResult` and
  `HttpPaginatedResponse` alike.
- **Root cause:** `Ably::Models::PaginatedResult#pagination_url`
  (`core/lib/ably/models/paginated_result.rb`, ~line 176): the non-`./` branch is
  `pagination_header[id]`, which calls `pagination_header` with no argument. It should be
  `pagination_header(id)`. The server sends `./`-relative links, so production rarely hits
  this. With the one-character fix all 7 `paginated_result_spec.rb` tests pass (checked by
  monkeypatching).
- **Tests (`deviation:`):** `TG3/next-fetches-next-page-0`, `TG4/first-returns-first-page-0`,
  `TG/pagination-preserves-auth-4`, `TG/pagination-relative-urls-5`,
  `TG/pagination-presence-results-7`, `TG/pagination-includes-headers-8`,
  `TG/error-handling-on-next-9` (`unit/types/paginated_result_spec.rb`);
  `RSP3/get-pagination-next-page-2`, `RSP4/history-pagination-1`
  (`unit/presence/rest_presence_spec.rb`); `RSC6a/pagination-link-headers-3`
  (`unit/stats_spec.rb`); `RSC19d/pagination-with-link-headers-6` (`unit/request_spec.rb`).
- **Status:** open bug (a typo).

#### A failed decryption discards the decoding steps that succeeded

- **Spec point:** RSL6b. Test: `RSL6b/no-cipher-delivers-encrypted-1` (`unit/encoding/message_encoding_spec.rb`).
- **Spec says:** if decryption fails, deliver the message with the last successful decoding
  and the remaining `encoding`. For `utf-8/cipher+aes-128-cbc/base64` on a channel with no
  cipher, that's the base64-decoded bytes and `utf-8/cipher+aes-128-cbc`.
- **SDK:** delivers the original base64 text and the full `utf-8/cipher+aes-128-cbc/base64`,
  and logs the error.
- **Root cause:** `Ably::Modules::Encodeable#apply_encoders` decodes into a copy of the
  attributes and calls `set_attributes_object` only after the whole loop; the `CipherError`
  rescue never stores the partial result. Committing the copy in the rescue makes the test
  pass (checked).
- **Tests:** gated `deviation:`. **Status:** open bug.

#### Binary data Base64-encoded with MIME line breaks

- **Spec points:** RSL4c, RSL4d1. Test: `RSL4/encoding-fixtures-ably-common-0` (`unit/encoding/message_encoding_spec.rb`).
- **Spec says:** binary on the JSON protocol is a Base64 string.
- **SDK:** `MessageEncoders::Base64#encode` (`core/lib/ably/models/message_encoders/base64.rb`)
  uses `::Base64.encode64`, which adds a newline every 60 characters and a trailing one:
  `deadbeef` goes out as `"3q2+7w==\n"`, not `"3q2+7w=="`. The server tolerates it, but it
  isn't the canonical encoding the fixtures hold. `strict_encode64` makes the test pass
  (checked). `RSL4c/binary-base64-json-protocol-0` passes anyway, because it decodes before
  comparing.
- **Tests:** gated `deviation:`. **Status:** open bug (minor).

#### PresenceMessage has no `extras` reader

- **Spec points:** TP3i (and TP5). Tests: `TP3a/presence-message-attributes-0`,
  `TP3/presence-from-json-0` (`unit/types/presence_message_types_spec.rb`).
- **SDK:** `Ably::Models::PresenceMessage` has no `extras` reader, so `msg.extras` raises
  NoMethodError. The attribute is kept internally and appears in `#as_json`, so
  `TP3/presence-to-json-2` passes. Not tested: `PresenceMessage#size` sums only `data` and
  `client_id`, while TP5 says to size it like TM6, which includes `extras`.
- **Tests:** gated `deviation:`. **Status:** open bug.

#### `Message#id` and `#timestamp` raise when no ProtocolMessage is assigned

- **Spec points:** TM2a, TM2f. Test: `TM/null-missing-attributes-0` (`unit/types/message_types_spec.rb`).
- **SDK:** with no `id`/`timestamp`, `Message#id` (`attributes.fetch(:id) { protocol_message.id! ... }`)
  and `Message#timestamp` fall back to `protocol_message`, which raises `RuntimeError:
  Message is not yet published with a ProtocolMessage`; the spec expects nil.
  `PresenceMessage#id` and `#timestamp` do the same, but no test here reaches them.
- **Tests:** gated `deviation:`. **Status:** open bug.

#### TokenRequest `ttl` and `capability` raise when absent

- **Spec points:** TE3, TE4, RSA5, RSA6.
- **Spec says:** with no TTL or capability given, the field is absent or null; the UTS
  reads `token_request.ttl` / `.capability` as null.
- **SDK:** `create_token_request` correctly leaves both out. Then `TokenRequest#ttl`
  (`attributes.fetch(:ttl) / 1000`) raises `KeyError`, and `#capability` raises
  `InvalidTokenRequest` "Capability is missing" (`core/lib/ably/models/token_request.rb`).
- **Tests (`deviation:`):** `RSA5/ttl-null-when-unspecified-0`,
  `RSA6/capability-null-when-unspecified-0` (`unit/auth/token_request_params_spec.rb`);
  `TE1/token-request-attributes-0` (`unit/types/token_types_spec.rb`), in which the
  ttl-in-seconds and capability-as-Hash assertions are adapted, so the gate covers only the
  absent-attribute failure.
- **Status:** open bug.

### Push

#### Push admin `save` returns the HTTP response, not the saved object

- **Spec points:** RSH1b3, RSH1c3.
- **Spec says:** the IDL gives `PushDeviceRegistrations#save(DeviceDetails) => io DeviceDetails`
  and `PushChannelSubscriptions#save(PushChannelSubscription) => io PushChannelSubscription`.
- **SDK:** both return whatever `client.put` / `client.post` returns, a `Faraday::Response`
  (documented `@return [void]`). The request is correct: the unit tests' PUT/POST path and
  body assertions pass before the result assertion fails, and the save succeeds on the sandbox.
- **Root cause:** `Ably::PubSub::Http::Push::DeviceRegistrations#save` and
  `Ably::PubSub::Http::Push::ChannelSubscriptions#save`
  (`core/lib/ably/pubsub/http/push/device_registrations.rb`, `channel_subscriptions.rb`)
  don't build a model from the response body.
- **Tests (`deviation:`):** unit `RSH1b3/save-put-device-details-0`,
  `RSH1b3/save-updates-existing-1` (`unit/push/push_device_registrations_spec.rb`),
  `RSH1c3/save-post-subscription-0`, `RSH1c3/save-updates-existing-1`
  (`unit/push/push_channel_subscriptions_spec.rb`); integration
  `RSH1b3/save-and-get-device-0`, `RSH1b3/update-device-registration-1`,
  `RSH1c3/save-and-list-subscriptions-0`, `RSH1c3/save-subscription-clientid-1`
  (`integration/push_admin_spec.rb`).
- **Status:** open bug.

#### Device ids are interpolated into push paths unescaped

- **Spec point:** RSH1b1. Test: `RSH1b1/get-url-encodes-deviceid-2` (`unit/push/push_device_registrations_spec.rb`).
- **Spec says:** `GET /push/deviceRegistrations/` + `encode_uri_component(deviceId)`.
- **SDK:** `DeviceRegistrations#get`, `#save` and `#remove` build
  `"/push/deviceRegistrations/#{device_id}"` with no escaping. With
  `'device/with special:chars'` the request is never sent: the space makes
  `Http::Client#send_request` raise `URI::InvalidURIError`. An id with `/` but no space
  would address a different resource; `:` is left raw.
- **Tests:** gated `deviation:`. **Status:** open bug; the same applies to `save` and
  `remove`, which no test exercises with such an id.

## Adapted Tests

Not recorded as deviations: ably-ruby returns `TokenDetails#expires`/`#issued`,
`TokenRequest#timestamp`, `Message#timestamp`, `PresenceMessage#timestamp` and `time()` as a
Ruby `Time` (TD3/TD4 allow this; the tests compare in milliseconds, and the proxy tests
assert `time()` returns a `Time`), and renders TokenParams as a
Hash in the TK2 test, its documented form. Presence `get`/`history` send `limit=100` /
`direction=backwards`, which their specs allow.

### The Bearer token is Base64-encoded

- **Spec points:** RSA3b, RSA4, RSA4b, RSA4b1, RSC10.
- **Spec says:** the UTS asserts `Authorization: Bearer <token>` with the raw token. RSA3b
  says the token is "optionally Base64-encoded", so the UTS asserts one of two permitted
  forms and is stricter than features.md. Worth raising upstream.
- **SDK:** `Auth#token_auth_header` always sends `Bearer <Base64(token)>` (`encode64`).
- **Tests:** compare against `"Bearer #{Base64.strict_encode64(token)}"` through a local
  `bearer(token)` helper carrying the DEVIATION comment:
  - `unit/auth/auth_callback_spec.rb`: `RSA8d/callback-invoked-for-auth-0`,
    `callback-returns-jwt-1`, `callback-returns-token-request-2`, `RSA8c/authurl-returns-jwt-4`;
    the gated authUrl tests use the same helper.
  - `unit/auth/auth_scheme_spec.rb`: `RSA3/token-auth-explicit-token-0`,
    `token-auth-token-details-1`, `RSA4/use-token-auth-forced-1`,
    `auth-callback-triggers-token-2`, `RSA1/token-auth-takes-precedence-0`,
    `RSC18/token-auth-over-non-tls-0`.
  - `unit/auth/authorize_spec.rb`: `RSA10a/authorize-default-params-0`.
  - `unit/auth/token_details_spec.rb`: `RSA16c/updated-after-expiry-renewal-2` (gated anyway).
  - `unit/auth/token_renewal_spec.rb`: `RSA4b/renewal-on-40142-0`,
    `RSA4b/renewal-on-token-error-5` and `RSA4b/renewal-via-authurl-2` (gated anyway),
    `RSA4b1/preemptive-renewal-with-offset-0`,
    `RSC10/request-retried-after-renewal-0`, whose mock routes on the same encoded value.
- **Status:** deliberate and permitted by RSA3b.

### TTLs and timeouts are in seconds

- **Spec points:** RSA5, TK2a, TE4, TO3l4.
- **Spec says:** TokenParams and TokenRequest `ttl` are in milliseconds, as is
  `httpRequestTimeout`.
- **SDK:** TokenParams `ttl` is in seconds, `Auth#create_token_request` multiplies by 1000
  for the wire, and `TokenRequest#ttl` divides the wire value by 1000. Both are documented.
  `http_request_timeout` is also in seconds (see "No ClientOptions object").
- **Tests (values ÷1000):** `RSA8d/callback-receives-token-params-3`
  (`unit/auth/auth_callback_spec.rb`), `RSA10g/authorize-saves-params-0`
  (`unit/auth/authorize_spec.rb`), `RSA5b/explicit-ttl-preserved-0`,
  `RSA5d/explicit-ttl-overrides-default-0` (`unit/auth/token_request_params_spec.rb`),
  `TE/token-request-from-json-2` (`unit/types/token_types_spec.rb`, asserts 7200); also
  inside the gated `RSA10b/authorize-explicit-params-0`, `RSA5c/ttl-from-default-params-0`
  and `TE1/token-request-attributes-0` (asserts 3600). The TK tests only store and read a
  Hash back, so they're unaffected. The authUrl query is a separate bug (Failing Tests, Auth).
- **Status:** deliberate.

### Capability reads back parsed, as a Hash

- **Spec points:** TD5, TE3, RSA6, RSA16a.
- **Spec says:** `capability` is the JSON string.
- **SDK:** `TokenDetails#capability` and `TokenRequest#capability` return `JSON.parse` of
  it. The wire value and the `as_json` form keep the string; `TE/token-request-to-json-1`
  asserts that unadapted.
- **Tests (compare with `JSON.parse(literal)`):** `RSA6b/explicit-capability-preserved-0`,
  `RSA6d/explicit-capability-overrides-default-0` (`unit/auth/token_request_params_spec.rb`),
  and inside the gated `RSA6c/capability-from-default-params-0`;
  `RSA16a/reflects-capability-1` (`unit/auth/token_details_spec.rb`);
  `TD1-0`, `TD/token-details-from-json-0`, `TE/token-request-from-json-2`
  (`unit/types/token_types_spec.rb`), and inside the gated `TE1/token-request-attributes-0`.
- **Status:** deliberate, long-standing public API.

## Mock Infrastructure Limitations

### The Host header is not visible to the mock

- **Spec point:** RSC15j. Test: `RSC15j/host-header-matches-request-0` (`unit/fallback_spec.rb`).
- **Spec says:** reads `request.headers["Host"]`.
- **Limitation:** ably-ruby sets no Host header; the transport (Typhoeus/libcurl, or
  Net::HTTP) writes it from the request URL below the Faraday adapter the mock replaces, so
  the mock's recorded headers never include one.
- **Tests:** adapted to assert that the library sets no Host header of its own (so the
  transport's, derived from the URL, is the one sent) and that the two requests went to
  different hosts. It can't observe the header on the wire.

### push_channels integration tests are skipped as the spec instructs

- **Spec says:** "If the sandbox or platform does not support push device registration,
  these tests should be skipped."
- **SDK:** a server library; `Client#device` and every `PushChannel` method raise
  `PushNotificationsNotSupported`.
- **Tests:** `RSH7a/subscribe-unsubscribe-device-0` and `RSH7b/subscribe-unsubscribe-client-0`
  (`integration/push_channels_spec.rb`) call `skip_unless_local_device_supported`, which
  calls `client.device` and skips on `PushNotificationsNotSupported`. The rest of each test
  is translated against `client.device = Ably::Models::LocalDevice.new(...)`,
  `subscribe_device` / `subscribe_client_id` etc., so it runs if the platform ever supports
  a device. This is the skip the spec asks for, not a harness gap; the unit tier gates the
  same missing support as a `deviation:`.

### Realtime harness gaps

- `unit/RTN20*` (4 tests, `unit/connection/network_change_spec.rb`): no mock network
  listener, and the client has no network-listener seam. Also `not_applicable:` (below).
- `unit/RTC12/constructor-string-detection-0` (`unit/client/realtime_client_spec.rb`):
  `realtime_client` can't build a client from a bare String credential while also passing
  the test seams.
- `unit/RTL6c2/queued-when-disconnected-1` (`unit/channels/channel_publish_spec.rb`): the
  mock accepts the immediate reconnect (RTN15a), so the client can't be held DISCONNECTED.
- All three have `skip 'harness: ...'`.

### The sandbox delivers a realtime patch as an update

- **Spec points:** RTL32, TM2v, MPD4, TM9.
- **UTS says:** a subscriber receives the `MESSAGE_PATCH` another client sends, with its
  `patches`, and applying it with `Message.applyPatch` to its copy of the message gives the
  message `getMessage()` returns.
- **Sandbox:** the client sends `action: 6` with `patches` (checked on the wire), and the
  stored message is patched, but subscribers receive a `MESSAGE_UPDATE` (action 1) carrying
  the already-patched data and no `patches`. With no `MESSAGE_PATCH` there is nothing for
  `applyPatch` to apply (TM9a refuses an update).
- **Tests:** `integration/RTL32/patch-message-observed-4` and
  `integration/RTL32/patch-json-text-apply-5` (`integration/mutable_messages_spec.rb`),
  both protocols. Each skips once the event arrives, if it isn't a `MESSAGE_PATCH`, so they
  run in full when the sandbox delivers patches. The patch itself and the stored result are
  still exercised by the REST `RSL15` tests.

## Not applicable

Tests for spec points ably-ruby deliberately doesn't implement, where features.md allows
that. They're tagged `not_applicable:` and always skipped, `RUN_DEVIATIONS` or not. They
aren't deviations and aren't counted as gaps.

### The options 2.0 removed

- **Spec points:** REC1b1, REC1c1, REC1c2, REC1d, REC1d1, REC1d2, REC2a1, REC2b, REC2c5,
  REC2c6, TO3k2.
- **Spec says:** features.md marks every one of these points **(optional, deprecated)** and
  says a library with no backwards-compatibility requirement may omit the options.
- **SDK:** ably-ruby 2.0 removed `environment`, `rest_host`, `realtime_host` and
  `fallback_hosts_use_default` (CHANGELOG #458, UPDATING.md). The client neither rejects
  nor reads them. Passing one is silently ignored, so a client upgraded from 1.x with
  `environment: 'sandbox'` still in its options sends its requests to production. Raising
  an error for a removed option would be a library change, which hasn't been made.
- **Tests:** 15 in `unit/fallback_spec.rb`, each a `not_applicable:` stub:
  `REC1b1/endpoint-conflicts-{environment-0,resthost-1,realtimehost-2,fallback-default-3}`,
  `REC1c1/environment-conflicts-{resthost-0,realtimehost-1}`,
  `REC2a1/fallback-hosts-conflicts-use-default-0`, `REC1c2/environment-sets-primary-domain-0`,
  `REC1d1/resthost-sets-primary-domain-0`, `REC1d2/realtimehost-sets-primary-domain-0`,
  `REC1d/resthost-precedence-over-realtimehost-0`, `REC2b/fallback-hosts-use-default-0`,
  `REC2c5/production-environment-fallback-domains-0`,
  `REC2c6/custom-resthost-no-fallbacks-0`, `REC2c6/custom-realtimehost-no-fallbacks-1`.
- **Related tests that still run:** in `unit/types/options_types_spec.rb`,
  `TO3/client-options-custom-hosts-1` gives `endpoint: 'custom.ably.example.com'` (the
  REC1b2 hostname form) in place of the spec's custom host and asserts `#primary_domain`;
  `TO/conflicting-options-validation-1` case 2 asserts that `endpoint` decides the host
  when `rest_host` is also given. `TG/pagination-relative-urls-5`
  (`unit/types/paginated_result_spec.rb`, gated by the PaginatedResult entry) uses
  `endpoint: 'rest.ably.io'` for the spec's `restHost`.

### Realtime: browser-only and OS-event points

- `unit/RTN23c/heartbeats-bounce-query-param-0` (`unit/connection/heartbeat_spec.rb`):
  `heartbeats=bounce` is for browser builds. The PING/PONG tests (RTN23c1) still run.
- `unit/RTN20a/network-loss-connected-disconnects-0`, `-connecting-disconnects-1`,
  `unit/RTN20b/network-available-disconnected-connects-0`,
  `unit/RTN20c/network-available-connecting-restarts-0` (`unit/connection/network_change_spec.rb`):
  RTN20 applies "when the client library can subscribe to the Operating System events";
  a server library doesn't.
- The RTN23a tests run: ably-ruby, like 2.x, takes the RTN23a branch (`heartbeats=true`)
  under `websocket_heartbeats_disabled: true` and RTN23b otherwise.

## Candidate issues

Distinct SDK root causes, most impactful first. Run from the repository root; integration
commands need the sandbox.

1. An authUrl/authCallback `TokenDetails` Hash without `issued` is sent as a TokenRequest (RSA8c, RSA4, RSA4b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/auth_callback_spec.rb -e 'authUrl invoked for authentication'`
2. Expiry is judged locally without a server time offset, so an expired token is renewed before it is sent, and with no means of renewal fails without 40171 (RSA4b1, RSA4b, RSA4a2): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/token_renewal_spec.rb -e 'renewal on token error after expiry'`
3. A clientId learned from a token is treated as configured, so a renewed token with a new clientId is rejected (RSA7, RSA15, RSA16c): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/client_id_spec.rb -e 'clientId updated after authorize'`
4. A mismatched token clientId is swallowed at construction, then breaks the first request with NoMethodError, with code 40012 and a lost `IncompatibleClientId` message (RSA15a, RSA15c, RSA7): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/client_id_spec.rb -e 'Incompatible clientId results in error'`
5. A token with no clientId is rejected when ClientOptions has one (RSA15a, RSA12a, RSA7d): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/client_id_spec.rb -e 'clientId passed to authCallback'`
6. Channel names are form-encoded (`+` for space) in request paths (RSL2, RSL8): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/channel/history_spec.rb -e 'history request URL format'`
7. Push device ids are interpolated into paths unescaped (RSH1b1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/push/push_device_registrations_spec.rb -e 'get URL-encodes deviceId'`
8. `request()` lets a caller's `Authorization` header replace the configured auth (RSC19b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/request_spec.rb -e 'cannot override authentication'`
9. Push admin `save` returns a `Faraday::Response`, not the saved object (RSH1b3, RSH1c3): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/push/push_device_registrations_spec.rb -e 'save issues PUT'`
10. Batch publish and batch presence are not implemented (RSC22, RSC24): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/batch_publish_spec.rb -e 'Single BatchPublishSpec sends POST'`
11. Token revocation is not implemented (RSA17): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/revoke_tokens_spec.rb -e 'revokeTokens sends POST request'`
12. `create_token_request` ignores `default_token_params` (RSA9h): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/token_request_params_spec.rb -e 'TTL from defaultTokenParams'`
13. TokenParams go to the authUrl as `client_id` and TTL in seconds (RSA8c1a, RSA8c1b, RSA12b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/client_id_spec.rb -e 'clientId sent to authUrl'`
14. A token error with no means of renewal re-raises 40142 instead of 40171 (RSA4a2): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/token_renewal_spec.rb -e 'no renewal without authCallback'`
15. `current_token_details` keeps a rejected token after a failed renewal (RSA16d): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/token_details_spec.rb -e 'null after token invalidation'`
16. A failed decryption discards the decoding steps that succeeded (RSL6b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/encoding/message_encoding_spec.rb -e 'still encrypted without a cipher'`
17. An error response from `request()` loses its headers, so `errorMessage` isn't `X-Ably-Errormessage` (HP6, HP7, HP8): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/request_spec.rb -e 'error message from header'`
18. A CloudFront 4xx isn't retried against a fallback host (RSC15l4): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/fallback_spec.rb -e 'CloudFront errors trigger fallback'`
19. Publish uses the legacy `/channels/<name>/publish` endpoint (RSL1b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/channel/publish_spec.rb -e 'publish with name and data'`
20. `PaginatedResult#pagination_url` typo `pagination_header[id]` breaks `next`/`first` on absolute Link URLs (TG4, TG5, HP1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/types/paginated_result_spec.rb -e 'next() method'`
21. An unsupported Content-Type on a 2xx raises with no 400/40013 (RSC8e2): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/rest_client_spec.rb -e 'unsupported Content-Type handling'`
22. TokenRequest `ttl` and `capability` raise when absent instead of returning nil (TE3, TE4, RSA5, RSA6): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/token_request_params_spec.rb -e 'TTL is null when not specified'`
23. `Message#id` and `#timestamp` raise with no ProtocolMessage instead of returning nil (TM2a, TM2f): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/types/message_types_spec.rb -e 'Null/missing attributes'`
24. No credentials raises a plain ArgumentError without 40106 (RSC1b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/auth_scheme_spec.rb -e 'Error when no auth method available'`
25. An oversized publish raises with no 40009 code (RSL1i): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/channel/publish_spec.rb -e 'message size limit'`
26. PresenceMessage has no `extras` reader, and `#size` omits it (TP3i, TP5): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/types/presence_message_types_spec.rb -e 'PresenceMessage attributes'`
27. ChannelMetrics lacks `object_publishers` and `object_subscribers` (CHM2g, CHM2h): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/channel/rest_channel_attributes_spec.rb -e 'parses all ChannelMetrics fields'`
28. `request()` has no version parameter (RSC19f, RSC19f1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/request_spec.rb -e 'explicit version parameter'`
29. Binary data is Base64-encoded with MIME line breaks (RSL4c, RSL4d1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/encoding/message_encoding_spec.rb -e 'Encoding fixtures from ably-common'`
30. No structured log events; the UTS may be over-specifying (TO3b, TO3c, TO3c2): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/logging_spec.rb -e 'structured events'`
31. No TokenParams type with `to_query_params`; the UTS may be over-specifying (TK1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/types/token_types_spec.rb -e 'TokenParams to query string'`

Not listed, as deliberate: `authorize()` keeping the constructor key (RSA8e, RSA10j), and the
missing `PushChannel`/`LocalDevice` (RSH7, RSH8).
