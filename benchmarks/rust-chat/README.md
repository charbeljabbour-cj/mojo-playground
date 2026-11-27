# Rust reference chat app

This is an optional comparison implementation of the Mojo Chat example. It uses
Rust's standard library and Linux `poll`/`flock` FFI, without a web framework or
external crates. Its app routes, demo replies, shared HTML/CSS/JS, data format,
validation limits, and synchronous storage operations follow the Mojo app.
The UI intentionally keeps the identical Mojo branding so response bytes match.

Run `make compare-rust` from the repository root. The Python benchmark helper
runs through uv, selects the pinned Rust toolchain, builds optimized native
binaries, verifies both apps, and runs the shared compiled `http-load` client.
Build artifacts go under the ignored root `build/` directory. See
`docs/mojo-vs-rust.md` for methodology and recorded results.

The Rust implementation is a measurement reference. It does not change the
project's primary Mojo framework direction or establish production readiness.
