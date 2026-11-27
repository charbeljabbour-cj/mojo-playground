# Mojo playground 🔥

A personal sandbox for learning and testing the [Mojo programming language](https://mojolang.org/).
Uses the pinned **Mojo 1.2.0** compiler, installed locally through `uv`. All starter examples run on CPU; no GPU is required.

## Get started

On Linux or macOS with a [supported CPU](https://mojolang.org/docs/manual/system-requirements/), install [uv](https://docs.astral.sh/uv/getting-started/installation/) and Git. Windows users should use WSL2.

```bash
git clone https://github.com/charbeljabbour-cj/mojo-playground.git
cd mojo-playground
uv sync --locked
uv run --locked mojo examples/hello.mojo
```

`uv` selects Python 3.12 and installs the compiler into `.venv`. You do not need a global Mojo installation or to activate the environment. `uv.lock` records the resolved dependencies.

## Try the examples

With Make installed:

| Command | What it does |
| --- | --- |
| `make hello` | Hello world |
| `make run` | Variables, lists, loops, imports, and Fibonacci |
| `make simd` | Four-lane CPU vector arithmetic |
| `make test` | Algorithm boundary and known-result checks |
| `make check` | Run all examples and checks |
| `make build` | Compile a native executable into `build/basics` |
| `make format` | Format the Mojo sources |

Without Make, inspect the corresponding commands in `Makefile`. For example:

```bash
uv run --locked mojo -I . examples/basics.mojo
uv run --locked mojo -I . tests/test_algorithms.mojo
uv run --locked mojo build -I . examples/basics.mojo -o /tmp/mojo-basics
/tmp/mojo-basics
```

The `-I .` adds the repository root to Mojo's module search path. Run these commands from the repository root.

## Experiment

Start in `examples/hello.mojo`, then explore `examples/basics.mojo` and `examples/simd.mojo`. Add your own `.mojo` files under `examples/`. Reusable functions live in `algorithms.mojo`, with checks in `tests/test_algorithms.mojo`. The starter integer algorithms assume nonnegative inputs and values that fit in `Int`.

For VS Code, install the recommended Mojo extension and select `.venv/bin/mojo` if the compiler is not detected automatically.

Run `make check` and `make build` to validate changes locally. GitHub Actions is not configured.

## Learn more

- [Installation](https://mojolang.org/install/)
- [Language basics](https://mojolang.org/docs/manual/basics/)
- [Mojo manual](https://mojolang.org/docs/manual/)

Mojo evolves quickly. This repository pins its toolchain so experiments remain reproducible; update the dependency and lockfile deliberately when trying a newer release.
