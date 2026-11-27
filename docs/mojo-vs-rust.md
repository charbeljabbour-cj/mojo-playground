# Mojo versus Rust: the same chat app

Measured 2026-11-27T13:01:24Z. These are comparisons of the current custom implementations on a shared Linux server, not a general ranking of the languages.

## Build time

Wall time in seconds; median of 3 trials, with observed minimum–maximum. Toolchain installation, dependency downloads, and building the load client are excluded. Both standard libraries are already supplied by installed toolchains.

| Build condition | Mojo seconds | Rust seconds |
| --- | ---: | ---: |
| Fresh project cache | 5.224 (5.033–6.087) | 0.672 (0.659–0.761) |
| Unchanged build command | 1.516 (1.485–1.660) | 0.020 (0.020–0.021) |
| Edited reply module | 5.287 (4.980–9.241) | 0.626 (0.621–0.712) |

Each trial copies the sources to a temporary workspace. The first build starts with an empty `MODULAR_CACHE_DIR` for Mojo and a fresh Cargo target directory. It leaves OS file caches and installed compiler/stdlib files warm. The second repeats the same build command. The third edits a used reply string in `chat_demo.mojo` / Rust `demo.rs` and rebuilds. Source copies and cache-directory creation are outside the timed command. Project caches are reused between these three conditions within each trial; they are never shared across trials.

The unchanged row measures different command behavior: Cargo detects no changes and skips rustc, while `mojo build` still invokes the compiler and produces an executable. The project's Python build helper can also skip unchanged Mojo builds; that helper is not timed here. The Rust release profile disables incremental compilation, uses 16 codegen units and no LTO, and otherwise follows ordinary optimized release settings. This small reference app has no external Rust crates.

Mojo command: `uv run --locked mojo build -O3 -I <workspace> <workspace>/examples/chat.mojo -o <workspace>/mojo-chat` with an isolated `MODULAR_CACHE_DIR`. Rust command: `cargo build --locked --release --bin rust-chat --manifest-path <workspace>/rust/Cargo.toml --target-dir <workspace>/rust-target` with `RUSTFLAGS='-C target-cpu=native'`. Mojo's default target uses the host CPU/features. Runtime binaries use those same optimization settings.

See the [Mojo build reference](https://mojolang.org/nightly/docs/cli/build/), [Cargo profiles](https://doc.rust-lang.org/cargo/reference/profiles.html), and [rustc code generation options](https://doc.rust-lang.org/rustc/codegen-options/index.html) for the compiler settings.

## HTTP performance

Median of trial throughput and of trial p95 latency. All responses must succeed; the load client aborts on a non-200 response or an I/O error. Ranges and individual trials are in the JSON snapshot and chart. Latency includes the complete HTTP response and reconnects after the server's 100-request keep-alive limit; the first socket per client is connected before timing starts.

| Workload | Clients | Mojo req/s | Rust req/s | Rust / Mojo | Mojo p95 ms | Rust p95 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| HTTP health | 1 | 16,394 | 18,250 | 1.11× | 0.088 | 0.079 |
| HTTP health | 8 | 48,046 | 54,173 | 1.13× | 0.249 | 0.224 |
| HTTP health | 32 | 50,725 | 56,479 | 1.11× | 0.874 | 0.786 |
| Conversation history | 1 | 1,624 | 2,640 | 1.63× | 0.653 | 0.490 |
| Conversation history | 8 | 1,775 | 3,192 | 1.80× | 6.353 | 3.658 |
| Conversation history | 32 | 1,802 | 3,092 | 1.72× | 20.002 | 13.975 |
| Conversation JSON | 1 | 2,057 | 3,412 | 1.66× | 0.528 | 0.331 |
| Conversation JSON | 8 | 2,334 | 4,097 | 1.76× | 5.109 | 2.918 |
| Conversation JSON | 32 | 2,321 | 3,834 | 1.65× | 18.888 | 11.694 |
| Rendered chat page | 1 | 1,520 | 2,776 | 1.83× | 0.944 | 0.395 |
| Rendered chat page | 8 | 1,872 | 3,189 | 1.70× | 6.157 | 3.479 |
| Rendered chat page | 32 | 1,852 | 3,336 | 1.80× | 19.937 | 13.531 |
| Persist message + demo reply | 1 | 363 | 643 | 1.77× | 3.585 | 1.881 |
| Persist message + demo reply | 8 | 388 | 714 | 1.84× | 31.177 | 17.407 |
| Persist message + demo reply | 32 | 389 | 743 | 1.91× | 75.302 | 39.978 |

## Matching work and measurement limits

Both implementations have one nonblocking Linux `poll` event loop, 128 maximum connections, 100 requests per connection, and synchronous app handlers. They share HTML templates, CSS and JavaScript. Both reload and decode the entire URL-encoded store for each application request, apply the same validation, select history in the same order, and serialize matching JSON. Page rendering reads the same two template files per request. The Rust version intentionally retains the same UI branding so response bodies match byte for byte.

Writes append a user message and deterministic local demo reply, serialize the full store to a temporary file, sync that file, then atomically rename it under a file lock. Both implementations use the same sequence, including reopening the temporary file before syncing. Neither syncs the parent directory. This benchmark does not establish crash-safe production persistence.

The seed contains 30 conversations, two messages each, and 18,032 bytes. Every trial resets to identical seed bytes. Read trials run for 1 second(s); writes use exactly 48 requests per trial so both versions perform equal work within the conversation size limit. Write p95 is a small-batch statistic; the full store grows during each batch. Connection mode is `keepalive`. Trials alternate server execution order.

The native Rust load client runs on CPU cores [2, 4]; each server runs alone on CPU 0. These are distinct physical cores according to Linux topology. The helper reports server and client CPU use separately. CPU counters have 10 ms-scale resolution on this host, making short write-trial percentages coarse. The client is closed loop, with one outstanding request per connection; this does not measure latency under a fixed external arrival rate, browser rendering, TLS, authentication, model inference, databases, or multi-core server scaling.

Loopback, warm files, small datasets, short trials, filesystem behavior, allocation/collection choices, stdlib differences, and other activity on the shared VM all affect these figures. Results compare these implementations and toolchains. The Rust reference follows the same architecture and data operations but is not an instruction-for-instruction translation. Neither implementation has been tuned based on these measurements. Use the observed trial ranges before drawing conclusions from small differences.

## Environment and validation

- Mojo: `Mojo 1.3.0.dev2026112705 (03c5ad77)`.
- Rust: `rustc 1.99.1 (58cf8f9c3 2026-10-13)`.
- CPU: AMD EPYC 7763 64-Core Processor; allowed logical CPUs [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15].
- Platform: `Linux-6.12.0-264.20.1.el10_3.x86_64-x86_64-with-glibc2.39`; load averages at completion: [3.1796875, 2.67236328125, 1.89404296875].
- Accessible cgroup CPU limit values: `['1200000 100000', 'max 100000']` (full hierarchy in raw JSON).
- Both implementations: Chat: 37 HTTP/application checks passed.
- 15 response/storage byte comparisons, including Unicode, escaping, literal template markers, follow-ups, renaming, and all four demo presets.
- `make format`, `make check`, `make build`, Rust formatting, Ruff and ty passed. The normal Mojo check also covers the helpdesk contract and transport regressions.

Reproduce with `make compare-rust`. Then run `uv run --locked python scripts/render_language_report.py build/mojo-vs-rust.json`. Rust is optional and pinned in `benchmarks/rust-chat/rust-toolchain.toml`; uv continues to manage the primary nightly Mojo app and Python development tools. Raw data and source SHA-256 hashes: [mojo-vs-rust.json](mojo-vs-rust.json). Interactive chart: [mojo-vs-rust.html](mojo-vs-rust.html).
