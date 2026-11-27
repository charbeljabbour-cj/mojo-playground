.PHONY: setup hello run simd test check build format

setup:
	uv sync --locked

hello:
	uv run --locked mojo examples/hello.mojo

run:
	uv run --locked mojo -I . examples/basics.mojo

simd:
	uv run --locked mojo examples/simd.mojo

test:
	uv run --locked mojo -I . tests/test_algorithms.mojo

check: hello run simd test

build:
	mkdir -p build
	uv run --locked mojo build -I . examples/basics.mojo -o build/basics

format:
	uv run --locked mojo format algorithms.mojo examples/*.mojo tests/*.mojo
