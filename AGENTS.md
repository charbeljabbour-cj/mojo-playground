# Mojo playground

Use `uv sync --locked` to install the pinned toolchain. Run commands via `uv run --locked mojo`.
This project uses Mojo 1.2.0; check its documentation before using older Mojo syntax.
Keep experiments under `examples/`, reusable code in root modules, and checks under `tests/`.
Run `make check` and `make build` after changing Mojo code. Use `make format` for formatting.
Keep credentials, private configuration, generated binaries, and virtual environments out of Git.
