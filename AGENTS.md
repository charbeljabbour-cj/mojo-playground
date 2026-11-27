# Mojo playground

This project tracks the latest Mojo nightly from the official Modular nightly index.
At the start of development, run `make setup` (or `make update-nightly`) to refresh the nightly, sync dependencies, and run checks and the native build. Fix compatibility issues against nightly rather than reverting to stable.
Use `uv sync --locked` only to reproduce the currently recorded toolchain. Run commands via `uv run --locked mojo`.
Check the installed version with `uv run --locked mojo --version` and consult the nightly documentation before using older Mojo syntax.
Keep `uv.lock` committed so each tested nightly remains reproducible; do not pin the project dependency to a stable version.
The helpdesk experiment should use Mojo for the server, application logic, persistence, and page rendering, without a Python backend. Use browser-native HTML/CSS and JavaScript only where needed.
The product direction is a custom-owned general-purpose Mojo application foundation. Build the HTTP/application layers ourselves; do not make a third-party web framework the app default or fork Lightbug without a specific request. Use standard system libraries and infrastructure where appropriate; do not invent cryptographic algorithms.
Keep Flare and Dodo as optional benchmark/reference adapters. Default setup, checks, builds, and run helpers must exercise custom without requiring their source checkouts or native wrappers. `make compare` explicitly builds/tests/benchmarks all adapters; `make compare-custom` measures only custom.
Use uv explicitly for all project tooling; do not introduce Pixi or Conda. Native framework wrapper libraries may use the system C/C++ toolchain and OpenSSL development headers. Python scripts are development/test clients, not application servers.
Compare the custom Mojo HTTP event loop, Flare, and Dodo against the same shared helpdesk core. Custom uses Linux nonblocking sockets/poll through libc; keep private stdlib and unfinished async-runtime internals out of it. Framework revisions and nightly compatibility patches are tracked in scripts/frameworks.json and patches/; fetched sources, native libraries, and ticket data stay ignored.
Use Mojo's formatter, compiler, model tests, and native builds for Mojo checks. Ruff and ty check the Python development scripts through uv; they do not check Mojo. Run make compare for the repeatable loopback benchmark, and report its client/shared-host limits.
Keep experiments under `examples/`, reusable code in root modules, and checks under `tests/`.
Run `make check` and `make build` after changing Mojo code. Use `make format` for formatting.
Keep credentials, private configuration, generated binaries, and virtual environments out of Git.

Mojo Chat is the second reference app, with explicitly selected local demo replies. Do not silently connect a real model or imitate model generation. Keep chat and helpdesk domain modules separate; both use web_core, web_forms, native_http, native_socket, and local_storage. No helpdesk imports belong in the reusable HTTP core. Default checks/builds cover both custom apps; benchmark references remain optional.
