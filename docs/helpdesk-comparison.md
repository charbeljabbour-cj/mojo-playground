# Helpdesk comparison: custom Mojo, Flare, and Dodo

Snapshot: 2026-11-27T11:41:35.333791+00:00. Compiler: **Mojo 1.3.0.dev2026112705 (03c5ad77)**.

**All three implementations now support HTTP keep-alive and respond while another TCP client remains idle.** Each passes the same 33 helpdesk contract checks and both transport probes. Custom additionally passes 22 regressions for framing, pipelining, request/connection limits, deadlines, and disconnected clients.

The dashboard, ticket detail, JSON API, and CSS remain byte-identical across adapters. All application code, storage, rendering, and server implementations are Mojo; Python is only uv-based development tooling and the external load/test client.

The original blocking custom baseline and its measurements are preserved in [the before-change report](helpdesk-comparison-before-keepalive.md) and [raw baseline data](helpdesk-comparison-before-keepalive.json). It is historical evidence, not the current server behavior.

## What changed in custom

The custom server now uses nonblocking Linux sockets and poll through libc, all written in Mojo. There is no custom C source or Python server. A single event loop owns each connection’s buffers, output offset, request count, and deadlines. It services ready sockets instead of waiting for any one client. Application handlers and file operations still execute synchronously; long application work can delay every socket.

HTTP/1.1 persists by default; HTTP/1.0 can opt in. Connection: close takes precedence. Framing uses Content-Length; surplus bytes are retained for subsequent pipelined requests, and responses stay ordered. Invalid/ambiguous framing closes the connection. Partial writes resume on readiness. Idle connections expire, and an absolute incomplete-request deadline defeats clients that continuously drip bytes.

Nightly’s public std.net API does not yet expose the raw readiness/deadline controls needed by this implementation. The Linux libc layer avoids private stdlib fields and unfinished async-runtime primitives. Custom is currently Linux-specific; other protocols, TLS, and production hardening remain outside this experiment.

Default limits: 128 simultaneous connections, 100 requests per connection, 5-second idle timeout, and 10-second absolute incomplete-request deadline. All are configurable in the [README](../README.md). At the connection cap, newly accepted sockets are closed while existing sockets continue.

## Observed behavior

| Concern | Custom | Flare | Dodo |
| --- | --- | --- | --- |
| Keep-alive on the same TCP socket | Passed | Passed | Passed |
| Answers with another idle client within 300 ms | Passed | Passed | Passed |
| Shared ticket/storage contract | 33 passed | 33 passed | 33 passed |
| Additional custom transport regressions | 22 passed | Not applicable | Not applicable |
| Transport | Handwritten Linux poll event loop | Flare Router + reactor | Dodo App + typed routes + reactor |
| Upstream source files patched for nightly | 0 | 2 | 7 |

Custom regressions include multiple requests on the same socket, pipelined bodies and headers split across reads, UTF-8 boundaries, HTTP/1.0 persistence rules, Connection: close, request limits, HEAD framing, rejecting malformed framing before a subsequent pipeline, four idle/partial clients, idle expiry, a dripping-client deadline, connection-cap recovery, and abandoned responses. These checks do not constitute exhaustive HTTP/security conformance testing.

## Measured results

The [interactive chart](helpdesk-comparison.html) switches workload, connection mode, concurrency, and metric. [Raw data](helpdesk-comparison.json) contains every individual trial, compiler/build metadata, and probe result.

### Fresh TCP connection for each request

| Server | Health req/s, c=1 | Health req/s, c=8 | Dashboard req/s, c=1 | Dashboard req/s, c=8 | Dashboard p95 ms, c=8 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Custom | 2,579 | 3,039 | 1,310 | 2,330 | 4.24 |
| Flare | 2,660 | 3,121 | 1,229 | 2,105 | 4.14 |
| Dodo | 2,637 | 2,878 | 1,055 | 2,188 | 4.02 |

### Keep-alive with default server connection limits

| Server | Health req/s, c=1 | Health req/s, c=8 | Dashboard req/s, c=1 | Dashboard req/s, c=8 | Dashboard p95 ms, c=8 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Custom | 5,071 | 5,643 | 1,761 | 2,545 | 4.49 |
| Flare | 5,519 | 4,642 | 1,746 | 2,595 | 5.32 |
| Dodo | 5,261 | 5,121 | 1,800 | 2,629 | 5.21 |

Values are medians across three rotated trials of 1,000 requests each, ten warmups, one worker/event loop, -O3 native binaries, and an identical 30-ticket dataset. Keep-alive gives each Python client worker its own HTTP connection and reconnects when the server closes it; custom defaults to 100 requests per connection. Warmup requests use fresh connections. Health does no storage I/O; dashboard includes file loading, parsing, and rendering.

Platform: `Linux-6.12.0-264.20.1.el10_3.x86_64-x86_64-with-glibc2.39`; 16 reported logical CPUs. The load client and servers share this host. No CPU isolation, multi-worker scaling, TLS, HTTP/2, HTTP/3, compression, or framework database-driver performance was tested.

This is a client-limited prototype comparison, not a maximum-throughput framework ranking. Trial ranges overlap and shared-host load affects results. The before/after snapshots were taken at different times; they are not a controlled speedup experiment.

| Server | Executable KiB | RSS after workload MiB | Observed recompile seconds | Compiler warnings |
| --- | ---: | ---: | ---: | ---: |
| Custom | 283 | 20.5 | 5.13 | 0 |
| Flare | 1,271 | 22.7 | 6.11 | 43 |
| Dodo | 1,981 | 23.0 | 8.94 | 73 |

Executable sizes exclude shared runtime/system libraries and upstream wrappers. RSS is a single Linux /proc observation including shared mappings, not peak/unique memory. Recompile timings use installed dependencies/compiler caches, not clean installs. Compiler warning counts are emitted diagnostics, mostly deprecated upstream syntax, not unique defects.

## Dependencies and maintenance

uv supplies the nightly compiler and Python development tools for every adapter. Native wrappers use system OpenSSL 3.5.9 and C/C++ compilers; no Pixi/Conda environment was introduced. Custom uses libc directly, while Flare needs TLS/filesystem wrappers and Dodo needs TLS/filesystem/process wrappers even for these plain HTTP entry points.

- [flare](https://github.com/ehsanmok/flare.git/tree/071c77328007170c9c6a5acfc69a28080d3c8d56): `071c77328007170c9c6a5acfc69a28080d3c8d56`
- [dodo](https://github.com/dodo-mojo/dodo.git/tree/b4a411e08663ff773b41dd3073f3a9df06f65139): `b4a411e08663ff773b41dd3073f3a9df06f65139`
- [json](https://github.com/ehsanmok/json.git/tree/c6016ca12ccccf3a06ab93a4eecacf884a2de864): `c6016ca12ccccf3a06ab93a4eecacf884a2de864`

Tracked patches: [Flare](../patches/flare-nightly.patch), [Dodo](../patches/dodo-nightly.patch). They adapt Optional search results, stderr descriptors, string lifetimes/origins, and Dodo’s newly reserved guard variable. No checks or features were disabled. Patch counts describe these revisions on this nightly and do not predict future maintenance.

The former two-feature gap is now closed. Keep all three to compare learning/maintenance costs and framework facilities. Custom is no longer blocked by an idle socket, but its handwritten parser and event loop are code we own; matching these two probes does not establish parity with every framework protocol or operational feature.

## Verification and reproduction

make check, make build, Mojo model tests, Ruff/ty for Python helpers, and the full comparison passed. All three apps were opened in separate T3 browser tabs and their pages/styles loaded. The functional workflow suite remains HTTP-level testing; this is not a complete browser UI evaluation.

```bash
make setup
make compare
# Optional larger sample:
uv run --locked python tests/compare_helpdesk.py --requests 3000 --trials 5
```

The latest run is written to ignored build/helpdesk-comparison.json. The adjacent recorded JSON/chart are this snapshot. Tests run in isolated temporary workspaces and do not modify the browser demo tickets under data/.
