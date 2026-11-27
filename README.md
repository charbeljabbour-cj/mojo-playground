# Mojo playground 🔥

A sandbox for pushing the **latest Mojo nightly** into a full-stack IT helpdesk.
The application foundation is **custom-owned Mojo**, used by the helpdesk and chat
examples, starting with our own
nonblocking HTTP/1.1 event loop over Linux sockets. The default setup, tests,
builds, and run helpers use custom only. [Flare](https://github.com/ehsanmok/flare)
and [Dodo](https://github.com/dodo-mojo/dodo) stay available as optional benchmark
references against the same helpdesk workflow.

The application server, ticket rules, local persistence, and HTML rendering are
Mojo. The browser receives HTML and CSS; no JavaScript is needed for these
workflows. Python helpers fetch/build dependencies and act as external HTTP test
and benchmark clients. They are not web servers or application dependencies.
**uv manages the project's compiler and development tools. No Pixi or Conda is
required.** All examples run on CPU.

The longer-term goal is a reusable foundation for production Mojo apps. See the
[production foundation plan](docs/production-foundation.md) for the proposed stack,
current gaps, first end-to-end milestone, and release gates. The running apps
remain local prototypes.


## Try the second app: Mojo Chat

```bash
make chat              # http://localhost:8083
```

A ChatGPT-style chat interface with saved conversations, title search,
rename/delete, copy/export, and light/dark appearance. Replies are **local demos**;
no AI model is connected. The app reuses the same custom Mojo HTTP core as the
helpdesk and has no helpdesk module imports. See [the chat example](docs/chat-example.md)
for the shared/app-specific boundaries and verification limits.

## Start the helpdesk

For the custom app on Linux, install [uv](https://docs.astral.sh/uv/), Git, Make,
and the system linker/toolchain required by Mojo. The optional framework
benchmarks additionally need a C/C++ compiler and OpenSSL 3 development
headers/libraries (for example `build-essential libssl-dev` on Debian/Ubuntu).
The default custom path never fetches or builds their wrappers. Native builds have been tested on this server with OpenSSL
3.5.9. Framework compression, TLS serving, HTTP/2, and HTTP/3 are outside this
comparison and have not been validated by it.

```bash
make setup             # newest nightly, custom checks and native builds
make helpdesk-custom   # http://127.0.0.1:8080
```

For optional comparison, run the reference implementations in separate terminals:

```bash
make helpdesk-flare    # http://127.0.0.1:8081
make helpdesk-dodo     # http://127.0.0.1:8082
```

Create tickets, search/filter the queue, assign work, change priority/status, and
add replies. Each adapter starts with an empty independent workspace, persisted
under `data/custom`, `data/flare`, or `data/dodo`. Restarting a server preserves its
tickets. Stop a server with Ctrl-C.

To customize the port or data location:

```bash
HELPDESK_PORT=9090 HELPDESK_DATA_DIR=/tmp/my-helpdesk make helpdesk-custom
```

Run commands from the repository root. The servers bind to loopback only. This is
a local experiment without accounts, authorization, email, uploads, or a
production database. Storage uses a locked, atomically replaced local file with
an `fsync` before publication; it is not a transactional database or a guarantee
against every power-loss/filesystem failure. The custom HTTP transport now supports keep-alive and concurrent connections
using nonblocking Linux sockets and a `poll` event loop, written in Mojo through
libc. Each connection has separate input/output buffers, partial-write handling,
and idle/absolute request deadlines. Pipelined request bytes are retained and
responses stay ordered. HTTP/1.1 persists by default; HTTP/1.0 requires opt-in;
`Connection: close` and a per-connection request limit end persistence. Chunked
requests remain unsupported. Application handlers and storage operations still
run synchronously on the event-loop thread; a long handler can delay other clients.
The framework variants use their own reactors.

Custom transport limits can be configured at startup:

| Environment variable | Default | Allowed range |
| --- | ---: | ---: |
| `HELPDESK_IDLE_TIMEOUT_MS` | 5000 | 100–60000 |
| `HELPDESK_REQUEST_TIMEOUT_MS` | 10000 | 100–120000 |
| `HELPDESK_MAX_REQUESTS` | 100 | 1–10000 |
| `HELPDESK_MAX_CONNECTIONS` | 128 | 2–4096 |

Idle timeout applies while waiting for input or write progress; the absolute
request deadline prevents a client from keeping an incomplete request alive by
sending small fragments. At the connection cap, new sockets are closed while
existing connections continue. This custom socket layer currently targets Linux,
using supported libc calls instead of private Mojo networking internals or
unfinished async-runtime APIs. The original blocking `std.net` implementation is
represented in the recorded before-change comparison.

## Verify custom and benchmark the references

```bash
make helpdesk-test      # custom workflow + transport checks; no framework checkouts needed
make compare-custom     # benchmark custom only
make compare            # explicitly fetch/build/test/benchmark custom + Flare + Dodo
```

The contract asserts keep-alive on the same TCP socket and responsiveness with an idle client for each selected adapter. Custom additionally has 22 regressions for pipelining, framing, idle/request deadlines, connection/request limits, and disconnected clients.

The contract covers ticket creation, validation, search, filtering, assignment,
status/priority, comments, UTF-8, HTML escaping, concurrent writes, restart
persistence, failed writes, fragmented requests, and ambiguous HTTP framing.
When multiple adapters are selected, the harness also checks that the seeded
dashboard, ticket detail, ticket API, and stylesheet are byte-identical.

`make compare` saves raw measurements to `build/helpdesk-comparison.json`.
`make compare-custom` writes `build/helpdesk-custom-benchmark.json`. The test/load
client defaults to custom when `--adapters` is omitted.
Every server runs a compiled `-O3` binary with one worker and 30 identical tickets.
The client tests both fresh TCP connections and per-client keep-alive, measures
health and dashboard requests at concurrency 1 and 8, rotates adapter order
across three trials, and records
throughput, p50/p95 latency, binary size, and process RSS. The default is 1,000
requests per trial. This shared-host, Python-client loopback test compares this
prototype; it does not measure maximum framework throughput. It does not exercise
multi-worker scaling, TLS, HTTP/2, HTTP/3, compression, or framework database drivers.

For different sample sizes:

```bash
uv run --locked python tests/compare_helpdesk.py --requests 3000 --trials 5
# Include the optional references after building them:
uv run --locked python tests/compare_helpdesk.py --adapters custom flare dodo --requests 3000 --trials 5
```

See [the recorded comparison](docs/helpdesk-comparison.md) for the measured
snapshot and its limitations.

## Stay on the latest nightly

`make setup` and `make update-nightly` resolve the newest available Mojo from
`https://whl.modular.com/nightly/simple/`, install it, report the version, and run
custom checks and builds. Follow the [nightly docs](https://mojolang.org/nightly/docs/),
not older syntax examples. Compatibility failures should be fixed against
nightly rather than worked around by reverting to stable.

`uv.lock` records the exact tested compiler and tools. Normal run commands use
`uv run --locked` to keep a development session consistent. To reproduce the
recorded environment without upgrading, use `uv sync --locked`. Updates happen
when setup/update is invoked; there is no background schedule.

Optional benchmark framework source revisions are pinned separately in `scripts/frameworks.json`,
with small tracked nightly compatibility patches under `patches/`. Their cloned
sources and required native wrappers live in ignored `.deps/`. The helper uses
the uv-installed Mojo for all builds and compiles only the upstream wrappers
required for this uncompressed HTTP/1.1 experiment against system libraries.
Source packages are not installed into Python. To refresh framework revisions,
change the manifest, preserve any local dependency work, fetch fresh checkouts,
review/rebase the patches, and rerun the comparison.

## Tooling

| Language / purpose | Checks |
| --- | --- |
| Mojo | `uv run --locked mojo format`, compiler diagnostics, Mojo model tests, native builds |
| Python development helpers | `uv run --locked ruff check`, Ruff formatting, `uv run --locked ty check` |
| HTTP behavior | External contract and transport tests against custom by default; optional reference comparisons |

Ruff and ty do not analyze Mojo. There is no separate Mojo Ruff/ty equivalent
configured here; the compiler supplies Mojo type and lifetime checking.

| Command | Purpose |
| --- | --- |
| `make setup` / `make update-nightly` | Refresh nightly, install, check, build |
| `make check` | Starter examples, both app model/HTTP tests, Python tooling, custom transport tests |
| `make build` | Native starter, custom helpdesk, and chat binaries |
| `make chat` | Build/run the chat app on port 8083 |
| `make chat-test` | Check chat HTTP behavior with isolated test data |
| `make format` | Format Mojo and Python sources; fix Python lint findings |
| `make helpdesk-deps` | Fetch pinned framework sources, apply patches, compile required wrappers |
| `make helpdesk-build` | Build custom; reuse unchanged builds |
| `make helpdesk-build-all` | Explicitly build all benchmark adapters |
| `make compare-custom` | Test and measure custom only |
| `make compare` | Explicitly build, test, and measure all adapters |
| `make compare-rust` | Compare the complete chat app with its equivalent Rust implementation |

Use `make helpdesk-custom` without fetching framework dependencies to explore
just the custom networking path. Build logs and timings are kept under
`build/`. `uv run --locked python scripts/helpdesk.py build all --force` forces a
fresh compile while retaining dependency/compiler caches.

For VS Code, install the recommended Mojo extension and select `.venv/bin/mojo`
if it is not detected automatically. GitHub Actions is not configured.

## Repository layout

- `helpdesk_model.mojo`, `local_storage.mojo`: validation, ticket state, local persistence.
- `helpdesk_app.mojo`, `helpdesk_views.mojo`: shared routes and server-rendered pages.
- `web_core.mojo`, `web_forms.mojo`: shared HTTP application contract and web text/form helpers.
- `native_http.mojo`, `native_socket.mojo`: application-neutral HTTP framing and Linux socket event loop.
- `chat_*.mojo`, `examples/chat.mojo`, `examples/chat/`: the second app, its demo replies, and browser assets.
- `examples/helpdesk_{custom,flare,dodo}.mojo`: the three server entry points.
- `examples/helpdesk.css`: shared responsive styling.
- `tests/test_helpdesk.mojo`: Mojo model checks.
- `tests/compare_helpdesk.py`: external HTTP contract and comparison client.
- `scripts/helpdesk.py`, `scripts/frameworks.json`, `patches/`: uv build/dependency helpers.

The original learning examples remain available: `make hello`, `make run`, and
`make simd`. Reusable starter algorithms remain in `algorithms.mojo`, with tests
in `tests/test_algorithms.mojo`. `build/basics` is the compiled starter example.
Keep new experiments under `examples/`, reusable Mojo modules at the root, and
checks under `tests/`. Credentials, environments, fetched sources, runtime data,
and generated binaries stay out of Git.

## Mojo versus Rust

`make compare-rust` runs the same chat contract against both implementations,
checks identical HTML/JSON and persisted records, then measures HTTP performance
and compilation. The optional Rust toolchain is pinned in
`benchmarks/rust-chat/rust-toolchain.toml`; it is separate from the primary uv/Mojo
application. Install that toolchain through rustup before running the comparison.
No third-party Rust crates are required. Default Mojo checks and builds do not
require Rust.

Both versions use one Linux nonblocking `poll` event loop, the same browser
assets and templates, the same file locking/atomic storage operations, and
explicit local demo replies. The compiled Rust HTTP load client measures both
servers on separate CPU cores using temporary data. Rebuild timing uses isolated
project caches and temporary source copies, including a real reply-module edit.
Results include individual trials, toolchain versions, source hashes, CPU
placement, throughput, latency, and CPU use in `build/mojo-vs-rust.json`.

See [the measured comparison](docs/mojo-vs-rust.md) for results, exact build
conditions, and measurement limits. To change the trial length or connection mode:

```sh
uv run --locked python scripts/compare_languages.py --trials 3 --seconds 3 --mode keepalive
uv run --locked python scripts/compare_languages.py --mode fresh --output build/mojo-vs-rust-fresh.json
```
