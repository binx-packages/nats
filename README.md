# nats

A [NATS](https://nats.io) client for [BinX](https://github.com/binx-lang/compiler), written in BinX: core NATS, JetStream, the key-value and object stores, and services.

```sh
binx add github.com/binx-packages/nats
```

```
import nats

fn main() -> ! {
  let nc = nats.connect("nats://localhost:4222")?

  // Publish and subscribe...
  let orders = nc.subscribe("orders.>")?
  nc.publish("orders.montreal", "a poutine")?
  match orders.next_within(1_000)? {
    some(m) -> print("{m.subject}: {m.text()}")
    none -> print("nothing in a second")
  }

  // ...or keep messages in JetStream, and work through them.
  let js = nats.jetstream(nc)
  let _ = js.create_or_update_stream(nats.stream("ORDERS", ["orders.>"]))?
  let _ = js.create_or_update_consumer("ORDERS", nats.consumer("workers"))?
  for m in js.fetch("ORDERS", "workers", 10, 2_000)? {
    print(m.text())
    m.ack()?
  }

  nc.close()
}
```

What it does, in short:

- **Core NATS**: publish, subscribe, queue groups, requests and replies, headers, `drain`, `auto_unsubscribe`, limits on what a subscription keeps.
- **JetStream**: streams (mirrors, sources, republishing, subject transforms, time to live per message), publishing with acknowledgements and expectations, pull, ordered and push consumers, acknowledgements of every kind, direct reads.
- **Key-value store** (`create`, `update` by revision, history, watches) and **object store** (files of any size in chunks, checked with SHA-256, links, watches).
- **Services** (NATS micro): endpoints, groups, discovery (`$SRV.PING`, `INFO`, `STATS`), errors and statistics.
- **Connections that look after themselves**: reconnecting (with what was published meanwhile kept), servers announced by the cluster, lame duck mode, ping checks.
- **TLS** with certificates always checked (also TLS first, and client certificates), logins by user and password or token, and **WebSocket** (`ws://`, `wss://`).
- **One connection for many processes**: each subscription delivers through a process of its own, so one that stops reading slows nobody else down.
- **Time limits** on every operation, **tracing** for OpenTelemetry, and **failures with a kind** (`NotFound`, `Conflict`, `Forbidden`...).
- Tested against **NATS 2.10, 2.11 and 2.12**, with every line of the package run by the tests.

An example that uses most of it: [examples/orders.bx](examples/orders.bx).

## Contents

- [Connecting](#connecting)
- [Publishing and subscribing](#publishing-and-subscribing)
- [Requests and replies](#requests-and-replies)
- [Events](#events)
- [JetStream: streams](#jetstream-streams)
- [JetStream: publishing](#jetstream-publishing)
- [JetStream: consumers](#jetstream-consumers)
- [Key-value store](#key-value-store)
- [Object store](#object-store)
- [Services](#services)
- [Tracing](#tracing)
- [Failures](#failures)
- [Compared with Go and Rust](#compared-with-go-and-rust)
- [Server versions](#server-versions)
- [Tests](#tests)
- [License](#license)

## Connecting

```
let nc = nats.connect("nats://ana:s3cret@nats1.montreal.example,nats://nats2.montreal.example?name=orders")?
```

An address is one server or several, separated by commas, then settings after `?`. `nats://` connects in plain text unless the server asks for TLS; `tls://` always uses TLS. `ws://` and `wss://` connect over WebSocket (through proxies and load balancers that only let HTTP through), at the path given. The port is 4222 (80 and 443 for WebSocket) unless given. A user and password, or a token, go before the host; their characters can be written `%XX`.

| Setting | What it does | Default |
|---|---|---|
| `name` | Shown in the server's monitoring | |
| `token` | A token to log in with | |
| `no_echo` | `true`: don't receive what this connection publishes | `false` |
| `verbose`, `pedantic` | The server acknowledges and checks every message strictly | `false` |
| `ping_interval` | ms between pings that check the connection | 120000 |
| `max_pings_out` | Pings without an answer before the connection is taken as lost. A server that stops reading for as long (`ping_interval` × `max_pings_out`) is lost too | 2 |
| `connect_timeout` | ms to connect to one server | 2000 |
| `timeout` | ms `flush`, requests and the API wait for the server | 10000 |
| `reconnect` | `false`: don't reconnect when the connection is lost | `true` |
| `max_reconnects` | Tries per server before giving up on it (-1: never give up) | 60 |
| `reconnect_wait` | ms between tries of the same server | 2000 |
| `reconnect_jitter` | Up to this many ms more, at random | 100 (1000 with TLS) |
| `reconnect_buffer` | Bytes of publishes kept while reconnecting (0: none) | 8388608 |
| `retry_on_failed_connect` | `true`: keep trying if no server answers at first | `false` |
| `no_randomize` | `true`: try the servers in the order given | `false` |
| `ignore_discovered` | `true`: don't use the servers the cluster announces | `false` |
| `drain_timeout` | ms `drain` waits for subscriptions to finish | 30000 |
| `inbox_prefix` | The start of reply subjects | `_INBOX` |
| `pending_msgs`, `pending_bytes` | What a subscription keeps unread before dropping new messages | 524288, 64 MB |
| `cacertfile` | The certificate authorities to trust | the system's |
| `certfile`, `keyfile` | A client certificate and its key | |
| `tls_first` | `true`: TLS before anything else (servers with `handshake_first`) | `false` |
| `creds` | A credentials file (`.creds`, from `nsc`): a user JWT and its NKey seed | |
| `nkey_seed_file` | A file with an NKey seed (`SU...`), to log in by NKey | |
| `user_jwt_file` | A file with a user JWT, signed for with `nkey_seed_file`'s seed | |

### NKeys and credentials files

Servers in operator mode (Synadia Cloud, or your own with `nsc`) log users in with a **credentials file**: a user JWT and the NKey seed that proves it's yours. Servers with `nkey` users take the seed alone. The seed never leaves your program: the server sends a random nonce, the package signs it with Ed25519, and only the signature goes back.

```
let nc = nats.connect("tls://connect.ngs.global?creds=/etc/montreal/orders.creds")?
let nc = nats.connect("nats://nats1.montreal.example?nkey_seed_file=/etc/montreal/user.nk")?
let nc = nats.connect("nats://nats1.montreal.example?user_jwt_file=/etc/montreal/user.jwt&nkey_seed_file=/etc/montreal/user.nk")?
```

The files are read at every connection, so keys rotated on disk are used at the next reconnect. A missing file is `NotFound`, a file without a JWT or seed `Invalid`, and a key the server doesn't accept `Unauthorized`; seeds never appear in a message.

For tools and tests, the keys themselves:

```
let key = nats.nkey("SUAM...")?              // from a seed's text
print(key.public_key())                       // UDXU...
let sig = key.sign(nonce)                     // 64 bytes, Ed25519
nats.nkey_verify(key.public_key(), nonce, sig)  // true
let fresh = nats.new_nkey(nats.AccountKey)    // or UserKey, OperatorKey, ServerKey, ClusterKey
print(fresh.seed_text())                      // SA...
```

`tests/data/keys/main.bx` shows how to make operator, account and user JWTs with them.

`nc.status()` says `nats.Connected`, `nats.Reconnecting`, `nats.Draining` or `nats.Ended`; `nc.connected_url()`, `nc.servers()`, `nc.info()`, `nc.stats()`, `nc.rtt()` and `nc.max_payload()` tell the rest. `nc.drain()` lets every subscription finish what it received, then closes; `nc.close()` closes at once. Passwords and tokens never appear in a failure's message.

## Publishing and subscribing

```
nc.publish("orders.montreal", "a poutine")?
nc.publish_bytes("images.logo", logo)?
nc.publish_msg(nats.msg("orders.laval", "a bagel").set_header("Order-Id", "42"))?

let sub = nc.queue_subscribe("orders.*", "workers")?
while true {
  match sub.next() {
    some(m) -> print("{m.subject}: {m.text()} ({m.header_value("Order-Id") ?? "no id"})")
    none -> break
  }
}
```

`*` matches one word of a subject, `>` the rest. Clients in the same queue group share the messages: each goes to one of them. `sub.next_within(ms)` waits at most `ms`; `sub.unsubscribe()`, `sub.auto_unsubscribe(n)` (after `n` messages), `sub.drain()`, `sub.set_pending_limits(msgs, bytes)` and `sub.pending()` manage it. `nc.flush()` waits until the server has everything sent so far.

## Requests and replies

```
let tax = nc.request("tax.quebec", "1295", 2_000)?
print(tax.text())

// The other side:
let asks = nc.subscribe("tax.quebec")?
match asks.next() {
  some(m) -> m.respond("1488")?
  none -> {}
}
```

A request with no one listening fails at once with `Unavailable` and the field `no_responders`, instead of waiting for its time limit. `request_bytes` and `request_msg` (with headers) work the same way.

## Events

`nc.events()` gives a channel of what happens to the connection: `Disconnected(reason)`, `Reconnected(server)`, `Discovered(servers)`, `LameDuck` (the server is shutting down; the connection moves before it does), `ServerError(text)` (a refusal after the fact, like a permissions violation), `SlowConsumer(subject)` (a subscription dropped messages) and `Closed(reason)`.

## JetStream: streams

```
let js = nats.jetstream(nc)

var orders = nats.stream("ORDERS", ["orders.>"])
orders.max_age_ms = 7 * 24 * 3_600_000
orders.duplicate_window_ms = 120_000
orders.replicas = 3
let info = js.create_or_update_stream(orders)?
print("{info.state.messages} orders kept")
```

`StreamConfig` has every setting of JetStream's streams: limits (`max_msgs`, `max_bytes`, `max_age_ms`, `max_msgs_per_subject`, `max_msg_size`), `retention` (`nats.Limits`: until a limit removes them; `nats.Interest`: until every consumer has them; `nats.WorkQueue`: until one acknowledges them), `discard` (`nats.DiscardOld` or `nats.DiscardNew`), `storage` (`nats.File` or `nats.Memory`), `replicas`, `placement`, `mirror` and `sources` (with filters and transforms), `republish`, `subject_transform`, `compression` (`nats.NoCompression` or `nats.S2`), `allow_direct`, `allow_rollup`, `deny_delete`, `deny_purge`, `allow_msg_ttl`, `subject_delete_marker_ttl_ms`, `metadata`, and the 2.12 flags (`allow_atomic`, `allow_msg_counter`, `allow_msg_schedules`).

Also: `add_stream`, `update_stream`, `delete_stream`, `stream_info`, `stream_subjects`, `stream_names`, `streams`, `purge_stream`, `purge` (one subject, keep the last few, or up to a sequence), `get_msg`, `get_last_msg`, `get_next_msg`, `direct_get` (from any copy, with `allow_direct`), `delete_msg` (or erase it), and `account_info`. `nats.jetstream_domain(nc, "hub")` and `nats.jetstream_prefix(nc, "...")` reach JetStream in another domain or account.

## JetStream: publishing

```
let ack = js.publish_msg(nats.msg("orders.new", order_json)
  .with_msg_id("order-42")             // published twice: stored once
  .expect_last_subject_seq(17))?       // only if nobody changed it meanwhile
print("stored as #{ack.seq} in {ack.stream}")
```

Expectations (`expect_stream`, `expect_last_seq`, `expect_last_subject_seq`, `expect_last_subject_seq_on`, `expect_last_msg_id`) make a publish fail with `Conflict` instead of storing something out of date. `with_ttl_ms(ms)` and `with_ttl_never()` give one message its own time to live (2.11+), `with_rollup(nats.RollupSubject)` replaces what the subject had, and `nats.RollupAll` what the whole stream had. `js.publish_async(m)` sends without waiting and gives a future: `.wait()` gets the acknowledgement. The stream stores them in the order of the calls (one sent again, because no one answered while the stream chose its leader, comes later).

## JetStream: consumers

Three ways to read a stream:

```
// Pull: workers ask for messages when they're ready.
let _ = js.create_or_update_consumer("ORDERS", nats.consumer("workers"))?
let work = js.consume("ORDERS", "workers")?
while true {
  match work.next() {
    some(m) -> {
      handle(m)
      m.ack()?
    }
    none -> break
  }
}

// Ordered: every message once, in order, nothing to acknowledge. The
// client remakes the consumer from where it was if something is lost.
let replay = js.ordered_consumer("ORDERS", nats.ordered())?

// Push: JetStream sends to the consumer's deliver subject.
var c = nats.consumer("shipping")
c.deliver_subject = "deliver.shipping"
c.idle_heartbeat_ms = 5_000
c.flow_control = true
let _ = js.add_consumer("ORDERS", c)?
let shipping = js.push_consume("ORDERS", "shipping")?
```

`ConsumerConfig` has every setting of JetStream's consumers: `deliver_policy`, `ack_policy`, `replay_policy`, `ack_wait_ms`, `max_deliver`, `backoff_ms`, `filter_subjects`, `max_ack_pending`, `max_waiting`, `headers_only`, `inactive_threshold_ms`, `replicas`, `memory_storage`, `sample_freq`, `metadata`, priority groups (`priority_groups`, `priority_policy`), and push settings.

| Setting | Values |
|---|---|
| `deliver_policy` | `nats.DeliverAll` (from the first message, the default), `nats.DeliverLast`, `nats.DeliverNew`, `nats.FromSequence` (with `opt_start_seq`), `nats.FromTime` (with `opt_start_time`), `nats.LastPerSubject` |
| `ack_policy` | `nats.AckExplicit` (each message, the default), `nats.AckAll` (one covers all before it), `nats.AckNone` |
| `replay_policy` | `nats.ReplayInstant` (the default), `nats.ReplayOriginal` (at the pace they were stored) |
| `priority_policy` | `nats.NoPriority` (the default), `nats.Overflow`, `nats.PinnedClient` (2.11+), `nats.Prioritized` (2.12+) |

`js.fetch(stream, consumer, batch, wait_ms)` gets up to `batch` messages at once; `fetch_no_wait` only those ready now; `fetch_with(nats.pull(...))` sets every option. `consume_with(stream, consumer, options)` sets the batch size, byte limit, expiry and heartbeat of a continuous pull. Each message can be `ack()`ed (or `ack_sync()`, which waits for the server), `nak()`ed (or `nak_after(ms)`), extended with `in_progress()`, or ended with `term()` / `term_because(reason)`; `m.metadata()` says its stream, sequences, deliveries and how many wait behind it. Consumers can also be paused (`pause_consumer`, 2.11+), resumed, unpinned, listed and removed.

## Key-value store

```
let prices = js.create_or_update_key_value(nats.key_value_config("prices"))?
let rev = prices.put("poutine", "1295")?
let _ = prices.update("poutine", "1395", rev)?   // fails with Conflict if it changed
print(prices.get("poutine")?.text())

let changes = prices.watch("poutine")?
match changes.next_within(5_000) {
  some(e) -> print("{e.key} is now {e.text()} ({e.operation})")
  none -> print("no change")
}
```

`create` (only if absent), `create_with_ttl`, `update` (only from a revision), `get_revision`, `delete`, `delete_if`, `purge`, `keys`, `keys_matching`, `history`, `watch_all`, `watch_with` (with history, without deletes, keys only, updates only, from a revision), `purge_deletes` and `status`. Buckets can have a history, a time to live, limit markers (2.11+), replicas, mirrors and sources.

## Object store

```
let files = js.create_or_update_object_store(nats.object_store_config("invoices"))?
let info = files.put_file("2026/montreal-42.pdf", "out/montreal-42.pdf")?
print("{info.size} bytes in {info.chunks} chunks")
files.get_file("2026/montreal-42.pdf", "copy.pdf")?
```

Objects of any size are stored in chunks (128 KB unless set), and checked against their size and SHA-256 when read. `put`, `put_bytes`, `put_string`, `get`, `get_string`, `get_info`, `update_meta` (also renames), `delete`, `add_link`, `add_bucket_link`, `list`, `watch`, `seal` and `status`.

## Services

```
let svc = nats.add_service(nc, nats.service("tax", "1.0.0"))?
let quebec = svc.add_group("tax.quebec")
quebec.add_endpoint("sales", fn(r: nats.Request) {
  match r.text().to_int() {
    some(cents) -> r.respond("{cents * 114975 / 100000}") catch e {}
    none -> r.error("400", "send an amount in cents") catch e {}
  }
})?
```

Services answer NATS's discovery requests (`$SRV.PING`, `$SRV.INFO`, `$SRV.STATS`, for all services, one name, or one instance), count requests, errors and processing time per endpoint, and share each endpoint's requests in a queue group (`q` unless set). `svc.info()`, `svc.stats()`, `svc.reset()` and `svc.stop()`.

## Tracing

`nc.traced(start, end)` gives a copy of the connection that reports each operation, with OpenTelemetry's attribute names: `messaging.system` (`nats`), `messaging.operation.name` and `messaging.destination.name`; `end` gets `error.type` and `error.message` when it failed. The [observe](https://github.com/binx-packages/observe) package turns them into spans.

## Failures

| Kind | When |
|---|---|
| `Unauthorized` | A wrong user, password, token or certificate. |
| `Forbidden` | The user may not publish or subscribe there (a permissions violation), or JetStream refused (401, 403). |
| `NotFound` | No such stream, consumer, key, object or bucket. |
| `Conflict` | An expectation not met (a sequence, a revision), a name in use with other settings, a pinned client. |
| `Invalid` | Something wrong in what was asked: a subject, name or setting, a message too large. |
| `Unavailable` | No server could be reached, the connection is closed, no one answers (the field `no_responders`), or no answer in time (`timeout`). |
| `Failed` | Anything else, with the server's words. |

JetStream's failures carry the fields `code` and `err_code`, as the server sent them.

## Compared with Go and Rust

| | nats | [nats.go](https://github.com/nats-io/nats.go) (Go) | [async-nats](https://crates.io/crates/async-nats) (Rust) |
|---|---|---|---|
| Publish, subscribe, queue groups, requests, headers | ✅ | ✅ | ✅ |
| `no_responders`, drain, auto-unsubscribe, pending limits | ✅ | ✅ | ✅ |
| Reconnecting with a buffer, cluster discovery, lame duck | ✅ | ✅ | ✅ |
| TLS, TLS first, client certificates | ✅ | ✅ | ✅ |
| User and password, token | ✅ | ✅ | ✅ |
| NKeys and credentials files (`.creds`, JWT) | ✅ | ✅ | ✅ |
| WebSocket | ✅ | ✅ | ✅ |
| Streams: every setting, mirrors, sources, transforms, per-message TTL | ✅ | ✅ | ✅ |
| Publishing with acknowledgements, expectations, async | ✅ | ✅ | ✅ |
| Pull consumers (fetch, continuous) | ✅ | ✅ | ✅ |
| Ordered consumers | ✅ | ✅ | ✅ |
| Push consumers, flow control, heartbeats | ✅ | ✅ | ✅ |
| Pausing, priority groups, pinned clients (2.11+) | ✅ | ✅ | ✅ |
| Direct reads | ✅ | ✅ | ✅ |
| Key-value store, watches | ✅ | ✅ | ✅ |
| Object store, links | ✅ | ✅ | ✅ |
| Services (micro) | ✅ | ✅ | ✅ (feature) |
| A subscription that stops reading slows nobody else | ✅ | ✅ (slow consumer) | ❌ (a full channel blocks) |
| Time limit on every operation | ✅ | ❌ (contexts, when given) | ❌ (per request) |
| Tracing (OpenTelemetry spans) | ✅ | ❌ | ❌ |
| Failures with a kind (`NotFound`, `Conflict`...) | ✅ | ✅ (error values) | ✅ (error kinds) |

## Server versions

The package speaks NATS's text protocol, which has been the same since NATS 2.0, and JetStream's JSON API, whose answers it reads leniently (a field it doesn't know is skipped). Its tests run against NATS 2.10, 2.11 and 2.12 on every change, and once a week even when nothing changed. What only newer servers do (per-message time to live, pausing consumers, priority groups, limit markers) is refused clearly by older ones.

## Tests

```sh
./test.sh                     # NATS 2.12
NATS_VERSION=2.10 ./test.sh   # or 2.11
./test.sh --all               # all three, one after the other
```

`test.sh` starts NATS in Docker (with JetStream, TLS, client certificates, WebSocket, a token server and a two-server cluster), runs every test with coverage, then runs [examples/orders.bx](examples/orders.bx). Less than 100% of the package's lines run is a failure. What a healthy server never does (protocol garbage, odd JetStream answers, frames cut anywhere, a handshake gone wrong) is played by pretend servers (`tests/odd_test.bx`, `tests/js_odd_test.bx`, `tests/web_odd_test.bx`). The certificates in `tests/data/` are for these tests only: the key of their certificate authority was thrown away.

## License

Apache License, Version 2.0: see [LICENSE](LICENSE) and [NOTICE](NOTICE).
