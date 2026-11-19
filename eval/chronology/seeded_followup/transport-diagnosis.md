# Seeded follow-up transport diagnosis

The frozen failures establish an outstanding guarded request at the desktop deadline. A successful TCP connect in each trace gives no verified TLS, HTTP, provider receipt, processing, or usage result. Loopback reproduced the same adapter and guard outcomes with different failure phases. It also found a socket-cleanup gap during a stalled TLS handshake on the tested Dart SDK.

| Frozen run | Outstanding dispatch | Guarded call elapsed | Socket observation | Retained outer reservation |
|---|---|---:|---|---:|
| [7903bc5](run-7903bc5/report.md) | 2, first investigator request | 81.379 s | One IPv4 socket reported `SO_ERROR=0` after 1.547 s. Two IPv6 attempts reported `ENETUNREACH`. | $0.0159240 |
| [ff23f01](run-ff23f01/report.md) | 6, final writer request | 55.495 s | One IPv4 socket reported `SO_ERROR=0` after 6.301 ms. | $0.0200175 |

Both recorded desktop `cancelled`, outer `response_unverified`, and a saved turn failed at `deadline`. Both saved exact partial evidence without answer text or answer citations. Their known usage is from the earlier completed requests only. The carried reservation for all seven unknowns after `7903bc5` was $0.1265590. Both frozen evidence manifests verified.

## Dispatch and cancellation paths

- The desktop creates one `LiveModelRegistration` for the writer and investigator. It supplies the same absolute deadline to the registration and agent, and each admission crosses the archive/context fence and flushes the shared provider reservation before dispatch. The agent's deadline timer cancels the Genkit token, including the linked child token. The registration races the complete response against that cancellation and its own deadline timer. The token can win and produce a request outcome of `cancelled` while the saved turn records `deadline`. [Desktop wiring](../../../apps/agp/lib/desktop_controller.dart) · [Assistant](../../../packages/agp_agent/lib/src/assistant.dart) · [Investigator](../../../packages/agp_agent/lib/src/runtime.dart)
- The desktop default on the VM creates a new `package:http` client per attempt, backed by `IOClient` and `dart:io HttpClient` with the locked `http 1.6.0`. The SDK's default proxy selector can consult its environment. The default path sets no 15-second connection limit. The registration disables redirects and completes the `AbortableRequest` trigger and closes its owned client on cancellation. `IOClient.send` awaits `openUrl` before it attaches its abort handler. It can return response headers while the body is still streaming. [Provider adapter](../../../packages/agp_agent/lib/src/live_provider.dart)
- The seeded live test injected the study guard into that same registration. The surviving `historical_guard.dart` matches both frozen SHA-256 records. That guard checks the request profile, count, byte and token bounds, duplicate inputs and both budget caps. It flushes its reservation, creates its own fresh direct `IOClient` with a 15-second connection timeout and disables persistence for that POST. It buffers the entire response, checks status, and verifies the model, tier and usage bounds before forwarding a successful response. Its catch logs `response_unverified` and throws a single sanitized error. The registration signals abort without closing the injected client. The guard closes its inner client when `send` unwinds. [Guard digest in 7903bc5](run-7903bc5/evidence.json) · [Guard digest in ff23f01](run-ff23f01/evidence.json)

On this Dart SDK, the historical guard's direct connection timer covers the SDK's connect task, including the direct TLS handshake, and stops applying once the connection is usable. Both an injected pending connection task and a real stalled handshake hit that timer near 15 seconds in loopback. An ordinary connect-task stall behaving the same way would fail well before either observed live interval ended. The frozen traces do not identify which socket progressed to TLS, when the SDK's connection future resolved, or what happened after that. The no-headers and stalled-body fixtures also reproduce the historical outcome. These observations cannot assign either live failure to a particular phase.

## Loopback observations

Dart 3.13.5 on Linux with `http 1.6.0`. The harness rewrites the pinned origin only inside a test `HttpOverrides` adapter and forces direct loopback routing with a fresh fixture trust store. The connect stall substitutes an unresolved `ConnectionTask` because a user-space listening socket cannot deterministically withhold a TCP SYN-ACK. The handshake stall uses a real raw loopback peer that receives TLS bytes and sends none. The remaining wire cases use real TLS and HTTP/1.1 framing. Stall cases trigger the Genkit cancellation token 150 ms after the fixture reaches its stall. The two timeout controls leave that token alone. The guard code is copied byte for byte and receives a synthetic sentinel. No real credentials or paid traffic are involved.

| Fixture | Desktop default | Exact historical guard |
|---|---|---|
| Pending connect task | Cancellation returned in 14.140 ms, and SDK close called the task's cancel callback. | Registration returned in 0.472 ms after cancellation. The task and guard were still pending when the fixture released them. With cancellation withheld, the guard closed at 15.006 s from fixture start. |
| TCP connected, TLS stalled | Cancellation returned in 1.138 ms and called close. The server observed TLS bytes but no peer close during the following 80 ms before fixture cleanup. | Registration returned in 0.525 ms after cancellation. The guard remained pending until fixture cleanup. With cancellation withheld, it closed at 15.004 s. The server still observed no peer close before cleanup. |
| Verified TLS, headers stalled | SDK `openUrl` returned at 42.350 ms and exposed no response headers. The peer closed 9.364 ms after cancellation. | The inner SDK opened at 12.308 ms and exposed no response headers. The peer closed 1.722 ms after cancellation. |
| Headers and 249 body bytes delivered, HTTP frame stalled | Inner headers at 23.105 ms. Cancellation recorded `reading_response_body` and 249 bytes. | Inner headers at 15.730 ms. The guard exposed no headers to the registration and ended with `response_unverified`. |
| Peer closed 10 bytes short of declared length | `reading_response_body` plus `http_client`. The 249 received bytes contained a complete-looking JSON object with usage. | `awaiting_client_response` plus `client_error`. The guard ended with `response_unverified`. |
| Complete frame, invalid JSON | `response_body_complete` plus `response_protocol`. | `awaiting_client_response` plus `client_error`. |
| Untrusted certificate | `awaiting_client_response` plus `tls_handshake`. | `awaiting_client_response` plus `client_error`. |
| Complete valid response | Received with 12 input and 4 output tokens. | Received and metered the same usage. |

Timings are an example run with fixture-level monotonic clocks. Every scenario admitted once. The incomplete frame, including the complete-looking usage JSON, kept its full unknown reservation. Only complete valid responses in this matrix produced usage records. Cancellation closed the connected HTTP peer promptly during header and body stalls. During a direct TLS handshake, Dart's `RawSecureSocket.startConnect` forwards the original raw TCP task's cancel callback. After TCP succeeds, that callback no longer owns the winning socket. The peer-open observation after force-close is consistent with that SDK implementation. The result has a bounded observation window and does not establish an indefinite leak or the lifetime of a live provider socket.

A trusted peer is observable on the same exchange. The loopback certificate matched via `SecureSocket.peerCertificate` at 12.640 ms in the default arm, before `openUrl` returned at 13.007 ms. That arm used a test-only connection hook and the server never sent headers. With the ordinary `dart:io` response API, `HttpClientResponse.certificate` was available once the same request supplied headers. The `package:http` response interface used by production exposes neither the socket nor the certificate. The frozen TCP traces cannot recover peer identity. Future guard diagnostics for these finer milestones would need to observe the guard's own inner transport on the original request.

## Production change

The existing flushed outcome row now includes a `transport` object with client ownership, monotonic send and response milestones, HTTP status when available, byte count and an allowlisted error category when available. It preserves the existing outcome code and reservation. `before_send` covers local setup, including client creation failures after admission. `awaiting_client_response` covers the entire wait for the selected client's `send`. For a buffering client that can include the full response and guard validation. Byte counts are for the observed stream, which can be decoded or buffered by the client. `response_body_complete` indicates stream completion before response parsing or model validation. The journal records no host, raw exception, header values, response text, certificate, or new identifier. The transport, timeouts, trust settings, retry behavior, shared budgets and answer release gates retain their existing behavior.

## Reproduce offline

Run from the repository root with the already-resolved Dart package configuration, OpenSSL and the archived guard source. On Linux, this command limits the network namespace to loopback.

```bash
guard=../harborpulse-seeded-5a713be.aVYFJlSf/adapter/historical_guard.dart
unshare -Urn bash -c 'ip link set lo up && exec bash "$@"' \
  bash eval/chronology/seeded_followup/transport_loopback.sh "$guard"
```

The runner checks the guard hash, generates a temporary TLS fixture and emits 20 sanitized JSON lines. The two uncancelled 15-second controls account for most of its runtime. The unit regression also exercises a valid-looking usage object delivered in a stream that subsequently fails.

```bash
cd packages/agp_agent
unshare -Urn bash -c 'ip link set lo up && dart analyze --fatal-infos &&
  dart test test/src/live_provider_test.dart'
```
