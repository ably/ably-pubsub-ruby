# Deviations

This file lists where the derived tests depart from the Universal Test Specifications,
and why. Entries are grouped by root cause, not by test, so one entry can cover several
tests. The four headings are the ones `uts/docs/writing-derived-tests.md` asks for.
They appear in that order, even when a section has no entries. A `## Not applicable`
section and a `## Candidate issues` list follow them.

Test names below are UTS Test IDs (`rest/unit/...` or `rest/integration/...`, prefix
dropped where the tier is clear), with the spec file under `spec/uts/rest/` that holds them.
A test tagged `deviation:` holds the spec-correct assertion for behaviour the SDK gets
wrong; one tagged `spec_error:` is derived from a specification that is itself wrong. Both
are skipped unless `RUN_DEVIATIONS` is set. "Adapted" means the test asserts ably-ruby's
behaviour instead, with a `# DEVIATION:` comment at the site.

**Counts.** Unit tier: 528 examples (11 of them harness tests), 185 gated and 15 not
applicable; all 185 gated tests fail under `RUN_DEVIATIONS=1`. Integration tier: 122 examples, 39 pending: 37 gated and 2
`skip` (the two `push_channels` tests).
597 Test IDs in all.

**Most significant finding.** Every client built by the `ably-pubsub-server` package is
refused on token auth with 401/40167, on reads such as `history` as well as on publish.
See [the server package entry](#token-auth-is-refused-with-40167-for-every-client-the-server-package-builds).

**Choices that need a maintainer's decision:**

- `RSA10k/authorize-query-time-0` passes ungated only because `Auth#authorize` keeps the
  constructor key, which contradicts RSA10j. See UTS Spec Errors.
- The `batch_publish.md` fixtures (RSC22) were corrected to the v3+ `BatchResult` envelope,
  and the `revoke_tokens.md` fixtures partly so. See UTS Spec Errors.
- Whether a clientId learned from a token should be immutable, and whether an authUrl
  `TokenDetails` without `issued` is an SDK bug or a fixture fault. See Failing Tests, Auth.
- `PushChannel`/`LocalDevice` (RSH7, RSH8) are gated as unimplemented but could be
  reclassified as not applicable to a server library.

## UTS Spec Errors

### Local token-expiry detection required without a server clock offset

- **Spec points:** RSA4a2, RSA4b1, RSA16c, RSA10k.
- **UTS says:** a client holding an expired token detects it locally before sending. In
  `RSA4a2/expired-token-no-renewal-0`, a client built from an expired `TokenDetails` with
  no means of renewal fails with 40171 and makes no request. In `RSA4b1/preemptive-renewal-0`
  and `RSA16c/updated-after-expiry-renewal-2`, an authCallback client renews before sending.
- **features.md says:** RSA4a2 is about the server's response: on a 401 with a 40140–40149
  token error, indicate 40171 and don't retry. Local detection is optional (RSA4b1), and
  only applies once the client has queried the server time and stored the clock offset
  (RSA10k), judging expiry by service time. None of these setups queries the time. A
  conforming client that sends the request gets the mock's 200 and succeeds, so it can't
  pass `RSA4a2/expired-token-no-renewal-0`.
- **SDK:** `Auth#authorize_when_necessary` checks expiry against the local clock when it
  has no offset (`Auth#current_time`), and counts a token as expired 15 s early
  (`TokenDetails::TOKEN_EXPIRY_BUFFER`). In the RSA4a2 case it then tries to sign a new
  token request and raises `TokenRequestFailed` ("Key Name and Key Secret are required…")
  with `code` nil, not 40171. No request is made.
- **Tests:** `RSA4a2/expired-token-no-renewal-0` (`unit/auth/auth_scheme_spec.rb`), gated
  `spec_error:`. `RSA4b1/preemptive-renewal-0` (`unit/auth/token_renewal_spec.rb`) passes
  as written and isn't gated. `RSA16c/updated-after-expiry-renewal-2`
  (`unit/auth/token_details_spec.rb`) is gated `deviation:` for an unrelated reason (the
  clientId change, under Failing Tests). Nothing needs fixing in the SDK; the spec needs
  fixing so SDKs that skip the optional check don't fail. If RSA4a2 is reworked to use a
  server 401/4014x, the missing 40171 is already recorded as a deviation
  (`RSA4a2/no-renewal-without-callback-0`, Failing Tests, Auth).

### RSA10j fixture answers the authUrl with a channel body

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

- **Spec points:** RSA15a, RSA15c, RSA7. Test: `RSA15a/token-clientid-must-match-0`
  (`unit/auth/client_id_spec.rb`).
- **UTS says:** `Rest(clientId: "my-client", tokenDetails: {clientId: "other-client"})`
  throws 40102 at construction.
- **features.md says:** RSA15c puts the REST error after "an auth request which uses a
  TokenDetails…". The RSA7 note says the timing "(constructor vs first use) may vary by
  implementation". features.md gives no error code; 40102 comes from the UTS.
- **SDK:** construction doesn't raise ("Mismatched token clientId", Failing Tests, Auth).
- **Tests:** gated `spec_error:`. The REST behaviour is covered with open timing by
  `RSA7/clientid-mismatch-error-1` and `RSA15c/incompatible-clientid-error-0`, both gated
  `deviation:`.

### RSA16d asserts that `authorize()` switches a client to basic auth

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

### revoke_tokens.md: bare-array fixtures, and millisecond timestamps where TRS2 says Time

- **Spec points:** RSA17c, BAR2, TRS2. Tests (`unit/auth/revoke_tokens_spec.rb`):
  `RSA17c/all-success-result-0`, `TRS2/success-result-attributes-0`, and the request-only
  tests RSA17g, RSA17b (both), RSA17e (both), RSA17f (all three) and
  `RSA17/request-uses-basic-auth-0`.
- **UTS says:** the file's own "Server Response Format" section gives the
  `{successCount, failureCount, results}` envelope, yet RSA17c_1 and TRS2_1 stub a bare
  legacy array and then assert the envelope's fields. The request-only tests stub bare
  arrays too. TRS2_1 compares `issuedBefore`/`appliesAt` with millisecond integers.
- **features.md says:** RSA17c returns a `BatchResult` (BAR2: `successCount`,
  `failureCount`, `results`). TRS2b and TRS2c type the two timestamps as `Time`.
- **Tests:** RSA17c_1 and TRS2_1 stub the envelope and keep the spec's assertions, with a
  `# UTS SPEC ERROR:` comment; TRS2_1 compares against `Time`s, with a NOTE. The
  request-only tests keep the bare arrays as written; when `revoke_tokens` lands, an
  implementation that parses the envelope may choke on them, and those fixtures will need
  correcting then. Every test in the file is gated anyway (unimplemented, Failing Tests).

### batch_publish.md mocks use the legacy (pre-v3) response format

- **Spec points:** RSC22b, RSC22c, BAR2, BPR2, BPF2, RSC7e, CSV2b.
- **UTS says:** every mock returns per-channel results directly: a bare
  `{channel, messageId, serials}` object for a single spec (RSC22c3), or a flat array.
  `RSC22_Headers1` asserts `X-Ably-Version: 2`.
- **features.md says:** RSC7e/CSV2b require `X-Ably-Version` to be the protocol version the
  SDK implements (ably-ruby sends `5`, `Ably::PROTOCOL_VERSION`). RSC22b says the response
  is an array of `BatchResult`s, one per spec, and the single-spec overload extracts the
  one element. `batch_presence.md`'s own "Server Response Format" describes that envelope
  for v>=3 and calls the flat format legacy, so the sibling specs contradict each other.
  ably-python measured the sandbox at v5 and got the envelope (ably/specification#559).
- **Tests:** every `unit/batch_publish_spec.rb` fixture is corrected to
  `[ {successCount, failureCount, results: [...]} ]` through `batch_response`, with a
  `# UTS SPEC ERROR:` note in the file header and at RSC22c3. Assertions stand as written,
  and the tests stay gated as unimplemented. `RSC22/standard-headers-included-0`
  (`RSC22_Headers1`) asserts `'2'` as written and is gated `spec_error:`.
  **Maintainer decision:** whether to keep the corrected fixtures.

### RSL1i size-limit fixture ignores the message name

- **Spec points:** RSL1i, TM6a. Test: `RSL1i/message-size-limit-0` (`unit/channel/publish_spec.rb`).
- **UTS says:** publishing `name: "event"` with `"x" * size` as data passes at 1024 bytes
  under `maxMessageSize: 1024`.
- **features.md says:** TM6a counts `name` as well as `data` (and `clientId`, `extras`), so
  that message is 1029 bytes and must be rejected. The fixture should shorten the data by
  the name's five bytes, or publish with no name.
- **Tests:** gated `spec_error:` and also `deviation:` (no 40009 code, Failing Tests,
  Channels and messages). Both gates skip it; it fails either way when run.

### Generated message ids asserted to be URL-safe base64

- **Spec points:** RSL1k1, RSAN1c4. Tests: `RSL1k1/message-id-format-1`
  (`unit/channel/idempotency_spec.rb`); `RSAN1c4/idempotent-id-generated-0`
  (`unit/channel/annotations_spec.rb`).
- **UTS says:** the id's base matches `[A-Za-z0-9_-]+`.
- **features.md says:** RSL1k1 and RSAN1c4 require only "base64-encoding a sequence of at
  least 9 bytes", with no alphabet.
- **SDK:** `SecureRandom.base64(9)`, the standard alphabet, so roughly a third of ids
  contain `+` or `/` and fail at random.
- **Tests:** `message-id-format-1` gated `spec_error:`; it pins `SecureRandom.random_bytes`
  to bytes whose standard encoding is `++++…` so the failure is deterministic under
  `RUN_DEVIATIONS`. The RSAN1c4 test is already gated by the missing annotations API and
  carries a NOTE.

### Single-message publish body asserted to be an array (not gated)

- **Spec points:** RSL1a, RSL1b. Test: `RSL1a/publish-name-and-data-0` (`unit/channel/publish_spec.rb`).
- **UTS says:** `body IS List`, while the NOTE directly above says SDKs MAY send a single
  message as an object or a one-element array. ably-ruby sends an object.
- **Tests:** every test in `publish_spec.rb` and `idempotency_spec.rb` that indexes a
  single-message body reads it through the shared `published_messages` helper that wraps an
  object in an array, per the note. Minor; the spec should drop the `IS List` assertion or
  the note. (`publish-name-and-data-0` is gated for the endpoint, Failing Tests.)

### RSC7d's Agent pattern rejects a hyphenated library name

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
  `Auth#auth_header`, auth.rb:592) on the first request that authenticates.
- **Tests:** gated `spec_error:`. The section's id-less "Additional Test" (token auth over
  HTTP allowed) sits in the same `it` after the failing assertion, so while the gate is on
  it doesn't run either.

### Spec points mislabelled in two type specs (not gated)

- `message_types.md`, `TM2a/message-attributes-0`: labels name TM2b, data TM2c, clientId
  TM2d, connectionId TM2e, encoding TM2g, extras TM2h and serial TM2i. features.md has
  clientId TM2b, connectionId TM2c, data TM2d, encoding TM2e, name TM2g, extras TM2i,
  serial TM2r; TM2h is `connectionKey`.
- `paginated_result.md`: items is labelled TG1, hasNext/isLast TG2, next TG3, first TG4.
  features.md: TG1 is the type, items TG3, next TG4, first TG5, hasNext TG6, isLast TG7.
- **Tests:** `unit/types/message_types_spec.rb` TM2a-0 and `unit/types/paginated_result_spec.rb`
  TG1-0 carry a `# UTS SPEC ERROR:` comment and pass.

### RSL4 fixture test loads a file ably-common doesn't have

- **Spec point:** RSL4. Test: `RSL4/encoding-fixtures-ably-common-0` (`unit/encoding/message_encoding_spec.rb`).
- **UTS says:** load `encoding.json` with `input_data`, `expected_wire_data`,
  `expected_encoding` and `use_binary_protocol`. No such file exists in
  ably-common/test-resources.
- **Tests:** drives `messages-encoding.json` (the file RSL6a1 names; same payloads with
  JSON-protocol wire data and encoding) in the encode direction (`expectedValue` or
  `expectedHexValue` in, `data`/`encoding` asserted on the wire) on the JSON protocol, with
  a `# UTS SPEC ERROR:` comment. Gated anyway, by the Base64 line-break deviation.

### A section with no Test ID

`message_encoding.md` "RSL4 - Empty object encoding" has no Test ID, so it isn't derived.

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
- **Tests:** all 13 in `unit/batch_presence_spec.rb`; 27 of 28 in `unit/batch_publish_spec.rb`
  (the 28th is the `X-Ably-Version` spec error); all 3 in `integration/batch_presence_spec.rb`
  on both protocols. In the integration tests the realtime `enter_client` setup succeeds,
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
- **Tests:** all 17 in `unit/auth/revoke_tokens_spec.rb` (NameError). All 4 in
  `integration/revoke_tokens_spec.rb`: `RSA17d` and `RSA17e` fail with NameError;
  `RSA17g/revoke-token-prevents-use-0` and `RSA17c/mixed-success-failure-0` fail earlier,
  at the 40167 realtime connect (Server package, below), and their gate names both causes.
- **Status:** open (unimplemented).

#### Message read, versions, patch and annotation APIs

- **Spec points:** RSL11, RSL14, RSL15 (patch), RSL15g, RSL15h, MPD3, TM5, TM2v, MPA2, MPD2,
  MPD4, MPH2, MPU2, MPP2, TM9; RSL10, RSAN1–RSAN3, TM2u, TM8a, TAN1, TAN2.
- **SDK:** `Ably::PubSub::Http::Channel` has `update_message`, `delete_message` and
  `append_message` and none of the following. `Message::ACTION`
  (`core/lib/ably/models/message.rb`) stops at `MESSAGE_APPEND` (5), so `ACTION[6]` raises
  KeyError. Message has no `patches` or `annotations`, and there are no `MessagePatches`,
  `MessagePatch*Operation`, `MessageAnnotations` or `Annotation` types, and no
  `Message.apply_patch`.
- **Tests, by feature:**
  - `getMessage` → `Channel#get_message(serial)`: all 4 in `unit/channel/get_message_spec.rb`;
    integration `RSL11/get-message-by-serial-0`, `RSL15/update-message-0` and
    `RSL15/delete-message-1` (the update/delete tests check their result through
    `getMessage`).
  - `getMessageVersions` → `Channel#get_message_versions(serial, params)`: all 3 in
    `unit/channel/message_versions_spec.rb`; integration `RSL14/get-message-versions-0`.
  - `patchMessage` → `Channel#patch_message(message)` (integration:
    `patch_message(Message(serial:, patches: Ably::Models::MessagePatches.new(data:, extras:)), operation)`),
    with `MessagePatches` and its operations as Hashes on `Message#patches`: all 6 in
    `unit/channel/patch_message_spec.rb`; all 4 in `unit/types/message_patch_types_spec.rb`
    (`Message::ACTION.MessagePatch`, `Message#patches`, `Ably::Models::MessagePatches`);
    all 18 in `unit/types/message_apply_patch_spec.rb`
    (`Ably::Models::Message.apply_patch(message, patch)`); integration
    `patch-message-3`, `patch-values-round-trip-0`, `patch-json-text-4`,
    `patch-encrypted-channel-rejected-0`.
  - Annotations → `Channel#annotations` (`Ably::PubSub::Http::Annotations`) with `publish`,
    `delete` and `get`, annotations written as Hashes (RSAN1a2 allows that) or
    `Ably::Models::Annotation.new(type:, name:)` and read back as `Ably::Models::Annotation`:
    all 10 in `unit/channel/annotations_spec.rb`; `TM2u/annotations-defaults-empty-0` and
    `TAN2/annotation-attributes-and-action-0` in `unit/types/mutable_message_types_spec.rb`;
    integration `annotation-lifecycle-0`, `get-annotations-paginated-0`.
- **Integration notes:** all in `integration/mutable_messages_spec.rb`, 10 per protocol
  (json and msgpack). `update_message`, `delete_message` and `append_message` succeed
  on both protocols, so those parts of the tests are sound. The tests fail at the
  missing methods.
- **Status:** open (unimplemented).

#### `Message#version` is a raw Hash, and nil when absent

- **Spec points:** TM2s, TM2s1, TM2s2.
- **SDK:** `Message#version` returns the wire Hash as received, with no `MessageVersion`
  type, and nil when the wire has no `version`. It should initialize one from `serial` and
  `timestamp`.
- **Tests:** `TM2s/version-populated-from-wire-0`, `TM2s1/version-defaults-from-message-0`
  (`unit/types/mutable_message_types_spec.rb`): NameError on `Ably::Models::MessageVersion`,
  then nil.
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
  raises there (auth.rb:705). `configure_client_id` enforces the same rule as a second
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

#### No error code when update, delete or append is given no serial

- **Spec point:** RSL15a. Test: `RSL15a/serial-required-throws-error-0` (`unit/channel/update_delete_message_spec.rb`).
- **Spec says:** error code 40003.
- **SDK:** `Channel#send_message_action` raises `Ably::Exceptions::InvalidRequest.new('Message serial is required…')`
  with no code. The request is correctly not sent.
- **Tests:** gated `deviation:`. **Status:** open bug.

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

- **Spec point:** RSC15l4. Test: `RSC15l4/cloudfront-error-triggers-fallback-0` (`unit/fallback_spec.rb`).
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

#### `ErrorInfo#cause` isn't an ErrorInfo

- **Spec point:** TI1. Test: `TI/errorinfo-nested-cause-1` (`unit/types/error_types_spec.rb`).
- **SDK:** `ErrorInfo.new(hash)` with a nested `cause` Hash returns it from `#cause` as an
  `IdiomaticRubyWrapper`, neither an ErrorInfo nor an exception. `ErrorInfo#cause`
  (`core/lib/ably/models/error_info.rb`) returns `attributes[:cause]` unconverted, though
  its doc says `@return [Ably::Models::ErrorInfo]`.
- **Tests:** gated `deviation:`. **Status:** open bug.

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

### Server package

#### Token auth is refused with 40167 for every client the server package builds

- **Spec points:** RSL1m4 (`publish.md`), RSA8 (`auth.md`), and the realtime setup of
  RSA17g/RSA17c (`revoke_tokens.md`).
- **Spec says:** a client holding a token publishes, reads and connects like any other.
  RSL1m4 expects the sandbox to reject a mismatched `clientId` with 40012/400; RSA8 expects
  a JWT's capability to allow the permitted channel and refuse the other with 40160/401.
- **SDK:** every client comes from `Ably::PubSub::Server.create_http_client` /
  `create_realtime_client`, which adds `ably-pubsub-server` to `Ably-Agent` whatever the
  auth method. The sandbox refuses such a client on token auth with 401/40167 "a
  connection or request may only declare itself as a server via a signed x-ably-clientType
  token claim". This happens on publish, on `history` (a GET; confirmed by hand) and on a
  realtime connection. Channel status (`GET /channels/<name>` through `client.request`) on
  a token was accepted in the integration runs, which is why the other RSA8 token tests
  pass; which endpoints enforce the check hasn't been mapped. The same token sent through
  `Ably::Internal.create_http_client`, which sends no server agent, works, and there the
  sandbox returns the 40012 RSL1m4 expects. So the agent causes the refusal; the spec is
  not wrong.
- **Root cause:** `Ably::PubSub::Server.options_with_side_agent` (`server/lib/ably/pubsub/server.rb`)
  declares the server side on every client. Whether a token issued through
  `Auth#request_token` could carry the `x-ably-clientType` claim hasn't been checked; the
  specifications' tokens don't.
- **Tests (`deviation:`; each fails with 40167 under `RUN_DEVIATIONS`):**
  `RSL1m4/clientid-mismatch-rejected-0` on json and msgpack (`integration/publish_spec.rb`);
  `RSA8/capability-restriction-4` (`integration/auth_spec.rb`);
  `RSA17g/revoke-token-prevents-use-0` and `RSA17c/mixed-success-failure-0`
  (`integration/revoke_tokens_spec.rb`), which fail at the realtime connect before reaching
  `revoke_tokens` (gate names both causes).
- **Status:** open; needs a product decision. With this package, nothing can use a token
  for these REST operations or open a realtime connection on one. Either the side
  shouldn't be declared on token auth, or tokens need a way to carry the claim.

## Adapted Tests

Not recorded as deviations: ably-ruby returns `TokenDetails#expires`/`#issued`,
`TokenRequest#timestamp`, `Message#timestamp` and `PresenceMessage#timestamp` as a Ruby
`Time` (TD3/TD4 allow this; the tests compare in milliseconds), and renders TokenParams as a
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
  - `unit/auth/token_renewal_spec.rb`: `RSA4b/renewal-on-40142-0`,
    `RSA4b1/preemptive-renewal-0`, `RSA4b/renewal-via-authurl-2` (gated anyway),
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

## Candidate issues

Distinct SDK root causes, most impactful first. Run from the repository root; integration
commands need the sandbox.

1. The server package declares the server side on token-auth clients, so token publish, `history` and realtime connections fail with 40167 (RSL1m4, RSA8, RSA17g): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/integration/publish_spec.rb -e 'ClientId mismatch rejection'`
2. An authUrl/authCallback `TokenDetails` Hash without `issued` is sent as a TokenRequest (RSA8c, RSA4, RSA4b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/auth_callback_spec.rb -e 'authUrl invoked for authentication'`
3. A clientId learned from a token is treated as configured, so a renewed token with a new clientId is rejected (RSA7, RSA15, RSA16c): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/client_id_spec.rb -e 'clientId updated after authorize'`
4. A mismatched token clientId is swallowed at construction, then breaks the first request with NoMethodError, with code 40012 and a lost `IncompatibleClientId` message (RSA15a, RSA15c, RSA7): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/client_id_spec.rb -e 'Incompatible clientId results in error'`
5. A token with no clientId is rejected when ClientOptions has one (RSA15a, RSA12a, RSA7d): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/client_id_spec.rb -e 'clientId passed to authCallback'`
6. Channel names are form-encoded (`+` for space) in request paths (RSL2, RSL8): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/channel/history_spec.rb -e 'history request URL format'`
7. Push device ids are interpolated into paths unescaped (RSH1b1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/push/push_device_registrations_spec.rb -e 'get URL-encodes deviceId'`
8. `request()` lets a caller's `Authorization` header replace the configured auth (RSC19b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/request_spec.rb -e 'cannot override authentication'`
9. Push admin `save` returns a `Faraday::Response`, not the saved object (RSH1b3, RSH1c3): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/push/push_device_registrations_spec.rb -e 'save issues PUT'`
10. Batch publish and batch presence are not implemented (RSC22, RSC24): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/batch_publish_spec.rb -e 'Single BatchPublishSpec sends POST'`
11. Token revocation is not implemented (RSA17): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/revoke_tokens_spec.rb -e 'revokeTokens sends POST request'`
12. `getMessage`, `getMessageVersions`, `patchMessage` (with `MESSAGE_PATCH`, `MessagePatches`, `Message.apply_patch`) and annotations are not implemented (RSL11, RSL14, RSL15, TM9, RSAN1–3, TAN2): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/channel/get_message_spec.rb -e 'getMessage sends GET'`
13. `create_token_request` ignores `default_token_params` (RSA9h): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/token_request_params_spec.rb -e 'TTL from defaultTokenParams'`
14. TokenParams go to the authUrl as `client_id` and TTL in seconds (RSA8c1a, RSA8c1b, RSA12b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/client_id_spec.rb -e 'clientId sent to authUrl'`
15. A token error with no means of renewal re-raises 40142 instead of 40171 (RSA4a2): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/token_renewal_spec.rb -e 'no renewal without authCallback'`
16. `current_token_details` keeps a rejected token after a failed renewal (RSA16d): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/token_details_spec.rb -e 'null after token invalidation'`
17. A failed decryption discards the decoding steps that succeeded (RSL6b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/encoding/message_encoding_spec.rb -e 'still encrypted without a cipher'`
18. An error response from `request()` loses its headers, so `errorMessage` isn't `X-Ably-Errormessage` (HP6, HP7, HP8): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/request_spec.rb -e 'error message from header'`
19. A CloudFront 4xx isn't retried against a fallback host (RSC15l4): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/fallback_spec.rb -e 'CloudFront errors trigger fallback'`
20. Publish uses the legacy `/channels/<name>/publish` endpoint (RSL1b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/channel/publish_spec.rb -e 'publish with name and data'`
21. `PaginatedResult#pagination_url` typo `pagination_header[id]` breaks `next`/`first` on absolute Link URLs (TG4, TG5, HP1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/types/paginated_result_spec.rb -e 'next() method'`
22. An unsupported Content-Type on a 2xx raises with no 400/40013 (RSC8e2): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/rest_client_spec.rb -e 'unsupported Content-Type handling'`
23. TokenRequest `ttl` and `capability` raise when absent instead of returning nil (TE3, TE4, RSA5, RSA6): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/token_request_params_spec.rb -e 'TTL is null when not specified'`
24. `Message#id` and `#timestamp` raise with no ProtocolMessage instead of returning nil (TM2a, TM2f): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/types/message_types_spec.rb -e 'Null/missing attributes'`
25. No credentials raises a plain ArgumentError without 40106 (RSC1b): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/auth/auth_scheme_spec.rb -e 'Error when no auth method available'`
26. An oversized publish raises with no 40009 code (RSL1i): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/channel/publish_spec.rb -e 'message size limit'`
27. Update, delete or append with no serial raises with no 40003 code (RSL15a): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/channel/update_delete_message_spec.rb -e 'serial required'`
28. `ErrorInfo#cause` returns the raw Hash, not an ErrorInfo (TI1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/types/error_types_spec.rb -e 'ErrorInfo with nested error'`
29. PresenceMessage has no `extras` reader, and `#size` omits it (TP3i, TP5): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/types/presence_message_types_spec.rb -e 'PresenceMessage attributes'`
30. ChannelMetrics lacks `object_publishers` and `object_subscribers` (CHM2g, CHM2h): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/channel/rest_channel_attributes_spec.rb -e 'parses all ChannelMetrics fields'`
31. `Message#version` is a raw Hash with no `MessageVersion` type, nil when absent (TM2s, TM2s1, TM2s2): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/types/mutable_message_types_spec.rb -e 'Message.version populated from wire'`
32. `request()` has no version parameter (RSC19f, RSC19f1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/request_spec.rb -e 'explicit version parameter'`
33. Binary data is Base64-encoded with MIME line breaks (RSL4c, RSL4d1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/encoding/message_encoding_spec.rb -e 'Encoding fixtures from ably-common'`
34. No structured log events; the UTS may be over-specifying (TO3b, TO3c, TO3c2): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/logging_spec.rb -e 'structured events'`
35. No TokenParams type with `to_query_params`; the UTS may be over-specifying (TK1): `RUN_DEVIATIONS=1 bundle exec rspec spec/uts/rest/unit/types/token_types_spec.rb -e 'TokenParams to query string'`

Not listed, as deliberate: `authorize()` keeping the constructor key (RSA8e, RSA10j), and the
missing `PushChannel`/`LocalDevice` (RSH7, RSH8).
