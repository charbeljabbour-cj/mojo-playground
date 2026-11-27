.PHONY: setup update-nightly hello run simd test check build format check-python helpdesk-deps helpdesk-build helpdesk-build-all helpdesk-custom helpdesk-flare helpdesk-dodo helpdesk-test compare compare-custom chat chat-build chat-test compare-rust

MOJO = uv run --locked mojo
PYTHON = uv run --locked python

setup: update-nightly

update-nightly:
	uv lock --upgrade-package mojo
	uv sync --locked
	uv run --locked mojo --version
	$(MAKE) check
	$(MAKE) build

hello:
	uv run --locked mojo examples/hello.mojo

run:
	uv run --locked mojo -I . examples/basics.mojo

simd:
	uv run --locked mojo examples/simd.mojo

test:
	uv run --locked mojo -I . tests/test_algorithms.mojo
	$(MOJO) -I . tests/test_helpdesk.mojo
	$(MOJO) -I . tests/test_chat.mojo

check-python:
	uv run --locked ruff check scripts tests/*.py
	uv run --locked ruff format --check scripts tests/*.py
	uv run --locked ty check scripts tests

check: hello run simd test check-python helpdesk-test chat-test

build:
	mkdir -p build
	uv run --locked mojo build -I . examples/basics.mojo -o build/basics
	$(PYTHON) scripts/helpdesk.py build custom
	$(PYTHON) scripts/helpdesk.py build chat

format:
	$(MOJO) format *.mojo examples/*.mojo tests/*.mojo
	uv run --locked ruff check --fix scripts tests/*.py
	uv run --locked ruff format scripts tests/*.py

helpdesk-deps:
	$(PYTHON) scripts/helpdesk.py deps

helpdesk-build:
	$(PYTHON) scripts/helpdesk.py build custom

helpdesk-build-all:
	$(PYTHON) scripts/helpdesk.py build all

helpdesk-custom:
	$(PYTHON) scripts/helpdesk.py run custom

helpdesk-flare:
	$(PYTHON) scripts/helpdesk.py run flare

helpdesk-dodo:
	$(PYTHON) scripts/helpdesk.py run dodo

helpdesk-test: helpdesk-build
	$(PYTHON) tests/compare_helpdesk.py --functional-only --output build/helpdesk-contract.json

compare: helpdesk-build-all
	$(PYTHON) tests/compare_helpdesk.py --adapters custom flare dodo

compare-custom: helpdesk-build
	$(PYTHON) tests/compare_helpdesk.py --adapters custom --output build/helpdesk-custom-benchmark.json

chat-build:
	$(PYTHON) scripts/helpdesk.py build chat

chat:
	$(PYTHON) scripts/helpdesk.py run chat

chat-test: chat-build
	$(PYTHON) tests/test_chat_http.py

compare-rust:
	$(PYTHON) scripts/compare_languages.py
