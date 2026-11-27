# Helpdesk comparison: custom Mojo, Flare, and Dodo

Archived before keep-alive/concurrent sockets were added to custom. See [the current comparison](helpdesk-comparison.md).

Snapshot: 2026-11-27T11:27:08.094059+00:00. Compiler: **Mojo 1.3.0.dev2026112705 (03c5ad77)**.

All three servers passed **33 HTTP contract checks each**, plus the shared Mojo model tests. Their seeded dashboard, ticket detail, ticket JSON API, and stylesheet are byte-identical. These are three transport adapters over one shared Mojo application, not three independently rewritten helpdesks.

The app implements ticket submission, listing/search/status filtering, assignment, status/priority updates, and replies. Server code, validation, persistence, and page rendering are Mojo; the UI is HTML/CSS. Python is only development tooling and the external HTTP test/load client. All tooling uses uv; no Pixi/Conda environment was installed.

## Measured results

The interactive chart is in [helpdesk-comparison-before-keepalive.html](helpdesk-comparison-before-keepalive.html); all individual trials and metadata are in [helpdesk-comparison-before-keepalive.json](helpdesk-comparison-before-keepalive.json).

| Server | Health req/s, c=1 | Health req/s, c=8 | Dashboard req/s, c=1 | Dashboard req/s, c=8 | Dashboard p95 ms, c=8 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Custom | 2,838 | 3,224 | 1,448 | 2,122 | 3.87 |
| Flare | 2,497 | 3,194 | 1,313 | 2,055 | 4.18 |
| Dodo | 2,601 | 3,257 | 1,335 | 1,992 | 4.23 |

Median throughput across three trials, 1,000 requests per trial, with ten warmup requests. Each server is an `-O3` native binary with one worker. Both workloads use fresh TCP connections for every request so the custom server can participate. The health route performs no storage I/O. The dashboard renders the same 30 tickets and includes file reads, parsing, and HTML rendering. Trial order rotates between adapters. The benchmark host and Python load client are shared, not isolated or CPU-pinned.

Platform: `Linux-6.12.0-264.20.1.el10_3.x86_64-x86_64-with-glibc2.39`; reported logical CPUs: 16.

The first short run varied widely; this recorded run uses longer trials. Even these measurements are client-limited and host-dependent. The small differences and overlapping ranges do **not** establish a general framework speed ranking. In particular, closing connections excludes the frameworks’ keep-alive benefit; multi-worker throughput, TLS, HTTP/2, HTTP/3, compression, and database-driver performance were not measured.

| Server | Executable KiB | RSS after workload MiB | Observed recompile seconds | Compiler warnings |
| --- | ---: | ---: | ---: | ---: |
| Custom | 269 | 20.5 | 4.83 | 0 |
| Flare | 1,271 | 22.6 | 19.33 | 43 |
| Dodo | 1,981 | 23.0 | 8.81 | 73 |

Executable size excludes shared Mojo runtime, OpenSSL, and upstream native wrapper libraries. RSS is a single Linux `/proc` observation after the workload, includes shared mappings, and is not peak/unique memory. Compile times are one observed recompile with installed dependencies/compiler caches, not clean installation times. Warning counts are diagnostics emitted by this build, mostly deprecated upstream syntax, not unique defects.

## Behavior and maintenance

| Concern | Custom | Flare | Dodo |
| --- | --- | --- | --- |
| Transport in this app | Nightly std.net + handwritten HTTP/1.1 | Flare Router + reactor | Dodo App + typed path parameters + reactor |
| Keep-alive probe | Closes each response | Passed | Passed |
| Health response while an idle socket remains open | Blocked | Responded within 300 ms | Responded within 300 ms |
| Shared ticket/storage contract | 33 passed | 33 passed | 33 passed |
| Upstream source files patched for this nightly | 0 | 2 | 7 |
| Locally compiled native wrappers | None for transport | TLS + filesystem | TLS + filesystem + process/signal |

The idle-client probe holds one TCP connection open without a request, then tries a health request on a separate connection. This demonstrates the current synchronous custom implementation’s head-of-line blocking. It is not an exhaustive slow-client/security test of either framework. The custom implementation has request-size limits and rejects ambiguous Content-Length and unsupported transfer coding, but has no read deadline.

Both framework entry points bind to loopback and use one worker. All adapters use the same local file store, not their framework-specific database facilities. The framework wrappers were built against system OpenSSL 3.5.9. This is a minimal uncompressed HTTP/1.1 setup, not validation of every dependency/version required by upstream optional features.

## Nightly compatibility patches

Pinned upstream revisions:

- [flare](https://github.com/ehsanmok/flare.git/tree/071c77328007170c9c6a5acfc69a28080d3c8d56): `071c77328007170c9c6a5acfc69a28080d3c8d56`
- [dodo](https://github.com/dodo-mojo/dodo.git/tree/b4a411e08663ff773b41dd3073f3a9df06f65139): `b4a411e08663ff773b41dd3073f3a9df06f65139`
- [json](https://github.com/ehsanmok/json.git/tree/c6016ca12ccccf3a06ab93a4eecacf884a2de864): `c6016ca12ccccf3a06ab93a4eecacf884a2de864`

Flare’s patch updates String.find’s new Optional result handling, stderr descriptor usage, and the origin used by its HPACK string span. Dodo needs those adjustments plus a renamed variable (`guard` is now syntax), additional Optional search-result handling, and a copied indentation string to keep its buffer valid across a mutating writer operation. Patches preserve behavior rather than disabling features or checks; upstream sources remain ignored.

Patch files: [Flare](../patches/flare-nightly.patch), [Dodo](../patches/dodo-nightly.patch). These counts are a snapshot of these revisions on this compiler; they do not predict future maintenance cost.

## What this suggests

Keep all three paths for exploration. The custom server is the smallest executable and exposes standard-library networking/HTTP implementation work directly. Its idle-client blocking and missing protocol features make it a learning baseline rather than the best default for a shared helpdesk.

Flare is a practical next baseline for the app: the common workflow works, its reactor avoids the observed idle-client block, and this snapshot needed fewer upstream compatibility edits. Dodo is useful for testing a higher-level typed application API; its compile-time path checks caught missing path parameters while wiring the adapter. This is an inference from this prototype and the observed integration work, not a production-readiness certification.

Authentication/authorization, production database behavior, operational hardening, and full browser interaction QA remain outside this local prototype. HTTP-level pages/forms/CSS were checked; no browser automation pass was performed.

## Reproduce

```bash
make setup
make compare
# Optional larger comparison:
uv run --locked python tests/compare_helpdesk.py --requests 3000 --trials 5
```

The latest run is written to ignored `build/helpdesk-comparison-before-keepalive.json`. This document, chart, and adjacent JSON are the recorded snapshot above; a new benchmark does not silently replace them. Normal tests use temporary workspaces and do not edit `data/`.
