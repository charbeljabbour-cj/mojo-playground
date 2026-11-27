"""Equivalent native Mojo/Rust chat benchmark. All application data is temporary."""

from __future__ import annotations

import argparse
import hashlib
import http.client
import json
import os
import platform
import resource
import shutil
import socket
import statistics
import subprocess
import tempfile
import time
import tomllib
from contextlib import contextmanager
from pathlib import Path
from typing import Any
from urllib.parse import urlencode

ROOT = Path(__file__).resolve().parents[1]
CRATE = ROOT / "benchmarks/rust-chat"


def run(command: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(command, text=True, capture_output=True, cwd=ROOT, **kwargs)
    if result.returncode:
        raise RuntimeError(f"{command[0]} failed:\n{result.stdout}\n{result.stderr}")
    return result


def request(port: int, path: str, fields: dict[str, str] | None = None) -> tuple[int, bytes]:
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    try:
        body = urlencode(fields) if fields is not None else None
        headers = {"Connection": "close"}
        if body is not None:
            headers["Content-Type"] = "application/x-www-form-urlencoded"
        connection.request("POST" if body is not None else "GET", path, body, headers)
        response = connection.getresponse()
        return response.status, response.read()
    finally:
        connection.close()


@contextmanager
def server(binary: Path, directory: Path, cpu: int):
    directory.mkdir(parents=True, exist_ok=True)
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    with (directory / "server.log").open("wb") as log:
        process = subprocess.Popen(
            [str(binary)],
            cwd=ROOT,
            env={**os.environ, "CHAT_PORT": str(port), "CHAT_DATA_DIR": str(directory)},
            stdout=log,
            stderr=log,
            preexec_fn=lambda: os.sched_setaffinity(0, {cpu}),
        )
        try:
            deadline = time.monotonic() + 10
            while True:
                if process.poll() is not None:
                    raise RuntimeError((directory / "server.log").read_text())
                try:
                    if request(port, "/health")[0] == 200:
                        break
                except OSError:
                    pass
                if time.monotonic() > deadline:
                    raise RuntimeError("Server did not start")
                time.sleep(0.01)
            yield process, port
        finally:
            process.terminate()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


def cpu_seconds(pid: int) -> float:
    # Skip parenthesized command name before indexing proc's utime/stime fields.
    fields = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
    return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


def cpu_quotas() -> dict[str, str]:
    """Record accessible cgroup-v2 limits, including enclosing slices."""
    cgroup = Path("/proc/self/cgroup").read_text().strip().split("::")[-1]
    directory = Path("/sys/fs/cgroup") / cgroup.lstrip("/")
    limits = {}
    for ancestor in [directory, *directory.parents]:
        if not ancestor.is_relative_to("/sys/fs/cgroup"):
            break
        path = ancestor / "cpu.max"
        if path.is_file():
            limits[str(path)] = path.read_text().strip()
    return limits


def choose_cpus() -> tuple[int, list[int]]:
    available = sorted(os.sched_getaffinity(0))
    distinct: dict[str, int] = {}
    for cpu in available:
        topology = Path(f"/sys/devices/system/cpu/cpu{cpu}/topology")
        key = (
            topology.joinpath("physical_package_id").read_text()
            + topology.joinpath("core_id").read_text()
        )
        distinct.setdefault(key, cpu)
    selected = list(distinct.values())
    if len(selected) < 3:
        raise RuntimeError("Need three distinct CPU cores for server/client isolation")
    return selected[0], selected[1:3]


def equivalent(mojo: Path, rust: Path, temporary: Path, cpu: int) -> tuple[bytes, list[str]]:
    checks: list[str] = []
    with server(mojo, temporary / "verify-mojo", cpu) as (_, mp):
        with server(rust, temporary / "verify-rust", cpu) as (_, rp):
            operations: list[tuple[str, dict[str, str] | None]] = [
                ("/", None),
                ("/chat.css", None),
                ("/chat.js", None),
                ("/api/messages", {"message": "Hello café 🦉 {{TITLE}} <script>"}),
                ("/c/1", None),
                ("/api/messages", {"id": "1", "message": "A follow-up"}),
                ("/api/conversations/1/rename", {"title": "{{CONTENT}} Café & work"}),
                ("/c/1", None),
                ("/api/conversations", None),
                ("/api/conversations/1", None),
            ]
            # Compare all four explicitly supported starter replies too.
            import re

            for prompt in re.findall(
                r'if message == "([^"]+)"', (ROOT / "chat_demo.mojo").read_text()
            ):
                operations.append(("/api/messages", {"message": prompt}))
            for path, fields in operations:
                left, right = request(mp, path, fields), request(rp, path, fields)
                if left != right:
                    raise AssertionError(f"Different response bytes: {path}\n{left}\n{right}")
                checks.append(path)
            left = (temporary / "verify-mojo/conversations.db").read_bytes()
            right = (temporary / "verify-rust/conversations.db").read_bytes()
            if left != right:
                raise AssertionError("Different persisted store format")
            checks.append("persisted store bytes")
    # Seed one canonical store through the actual Mojo application.
    directory = temporary / "seed"
    with server(mojo, directory, cpu) as (_, port):
        for index in range(30):
            if (
                request(port, "/api/messages", {"message": f"Benchmark conversation {index + 1}"})[
                    0
                ]
                != 200
            ):
                raise AssertionError("Seed failed")
    return (directory / "conversations.db").read_bytes(), checks


def compile_trials(cargo: str, temporary: Path, repeats: int) -> list[dict[str, Any]]:
    results: list[dict[str, Any]] = []
    for trial in range(repeats):
        workspace = temporary / f"compile-{trial}"
        workspace.mkdir()
        for source in ROOT.glob("*.mojo"):
            shutil.copy2(source, workspace / source.name)
        (workspace / "examples").mkdir()
        shutil.copy2(ROOT / "examples/chat.mojo", workspace / "examples/chat.mojo")
        shutil.copytree(CRATE, workspace / "rust", ignore=shutil.ignore_patterns("target"))
        cache = workspace / "mojo-cache"
        env = {**os.environ, "MODULAR_CACHE_DIR": str(cache), "RUSTFLAGS": "-C target-cpu=native"}
        commands = {
            "Mojo": [
                "uv",
                "run",
                "--locked",
                "mojo",
                "build",
                "-O3",
                "-I",
                str(workspace),
                str(workspace / "examples/chat.mojo"),
                "-o",
                str(workspace / "mojo-chat"),
            ],
            "Rust": [
                cargo,
                "build",
                "--locked",
                "--release",
                "--bin",
                "rust-chat",
                "--manifest-path",
                str(workspace / "rust/Cargo.toml"),
                "--target-dir",
                str(workspace / "rust-target"),
            ],
        }
        for condition in ("clean-project-cache", "unchanged", "edited-module"):
            if condition == "edited-module":
                for path in [workspace / "chat_demo.mojo", workspace / "rust/src/demo.rs"]:
                    text = path.read_text()
                    old = "This is a local demo reply"
                    if old not in text:
                        raise AssertionError(f"Missing edit marker in {path}")
                    path.write_text(text.replace(old, "This is an edited local demo reply"))
            for language in ["Mojo", "Rust"] if trial % 2 == 0 else ["Rust", "Mojo"]:
                start = time.perf_counter()
                run(commands[language], env=env)
                seconds = time.perf_counter() - start
                results.append(
                    {
                        "language": language,
                        "condition": condition,
                        "trial": trial + 1,
                        "seconds": seconds,
                    }
                )
                print(f"Compile {language} {condition}: {seconds:.3f}s", flush=True)
    return results


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trials", type=int, default=3)
    parser.add_argument("--seconds", type=float, default=1.0)
    parser.add_argument("--mode", choices=["keepalive", "fresh"], default="keepalive")
    parser.add_argument("--output", type=Path, default=ROOT / "build/mojo-vs-rust.json")
    args = parser.parse_args()
    if args.trials < 1 or args.seconds <= 0:
        parser.error("Trials and seconds must be positive")
    cargo = shutil.which("cargo") or str(Path.home() / ".cargo/bin/cargo")
    if not Path(cargo).is_file():
        raise RuntimeError("Install Rust with rustup; the comparison crate pins its toolchain")
    os.environ["RUSTUP_TOOLCHAIN"] = tomllib.loads((CRATE / "rust-toolchain.toml").read_text())[
        "toolchain"
    ]["channel"]
    target = ROOT / "build/rust-chat-target"
    rust_env = {**os.environ, "CARGO_TARGET_DIR": str(target), "RUSTFLAGS": "-C target-cpu=native"}
    run(
        [cargo, "build", "--locked", "--release", "--manifest-path", str(CRATE / "Cargo.toml")],
        env=rust_env,
    )
    mojo = ROOT / "build/chat-comparison"
    run(
        [
            "uv",
            "run",
            "--locked",
            "mojo",
            "build",
            "-O3",
            "-I",
            ".",
            "examples/chat.mojo",
            "-o",
            str(mojo),
        ]
    )
    binaries = {"Mojo": mojo, "Rust": target / "release/rust-chat"}
    client = target / "release/http-load"
    server_cpu, client_cpus = choose_cpus()
    checks = {}
    for language, binary in binaries.items():
        checks[language] = run(
            ["uv", "run", "--locked", "python", "tests/test_chat_http.py", "--binary", str(binary)]
        ).stdout.strip()
        print(f"{language}: {checks[language]}", flush=True)
    with tempfile.TemporaryDirectory(prefix="mojo-rust-comparison-") as name:
        temporary = Path(name)
        seed, parity = equivalent(mojo, binaries["Rust"], temporary, server_cpu)
        builds = compile_trials(cargo, temporary, args.trials)
        records: list[dict[str, Any]] = []
        workloads = [
            ("health", "/health", "GET", "", 0),
            ("history", "/api/conversations", "GET", "", 0),
            ("conversation", "/api/conversations/1", "GET", "", 0),
            ("page", "/c/1", "GET", "", 0),
            ("persist-message", "/api/messages", "POST", "id=1&message=Benchmark+followup", 48),
        ]
        for workload, path, method, body, count in workloads:
            for concurrency in (1, 8, 32):
                for trial in range(args.trials):
                    for language in ["Mojo", "Rust"] if trial % 2 == 0 else ["Rust", "Mojo"]:
                        directory = temporary / "runtime" / language
                        directory.mkdir(parents=True, exist_ok=True)
                        (directory / "conversations.db").write_bytes(seed)
                        with server(binaries[language], directory, server_cpu) as (process, port):
                            # Read warm-up leaves the identical seed unmodified.
                            for _ in range(10):
                                request(port, "/c/1")
                            before_cpu = cpu_seconds(process.pid)
                            before_client = resource.getrusage(resource.RUSAGE_CHILDREN)
                            result = run(
                                [
                                    str(client),
                                    str(port),
                                    path,
                                    str(concurrency),
                                    str(args.seconds),
                                    args.mode,
                                    method,
                                    body,
                                    str(count),
                                ],
                                preexec_fn=lambda: os.sched_setaffinity(0, set(client_cpus)),
                            )
                            after_client = resource.getrusage(resource.RUSAGE_CHILDREN)
                            data = json.loads(result.stdout)
                            data["server_cpu_percent"] = (
                                (cpu_seconds(process.pid) - before_cpu) / data["seconds"] * 100
                            )
                            data["client_cpu_percent"] = (
                                (
                                    after_client.ru_utime
                                    + after_client.ru_stime
                                    - before_client.ru_utime
                                    - before_client.ru_stime
                                )
                                / data["seconds"]
                                * 100
                            )
                            data["rss_kib"] = int(
                                next(
                                    line.split()[1]
                                    for line in Path(f"/proc/{process.pid}/status")
                                    .read_text()
                                    .splitlines()
                                    if line.startswith("VmRSS:")
                                )
                            )
                        records.append(
                            {
                                "language": language,
                                "workload": workload,
                                "concurrency": concurrency,
                                "trial": trial + 1,
                                **data,
                            }
                        )
                    print(
                        f"Runtime {workload}, {concurrency} clients, trial {trial + 1} complete",
                        flush=True,
                    )
        cpu_model = next(
            line.split(":", 1)[1].strip()
            for line in Path("/proc/cpuinfo").read_text().splitlines()
            if line.startswith("model name")
        )
        sources = [
            *ROOT.glob("*.mojo"),
            *CRATE.glob("src/*.rs"),
            CRATE / "Cargo.toml",
            CRATE / "Cargo.lock",
            CRATE / "rust-toolchain.toml",
            ROOT / "examples/chat.mojo",
            *ROOT.glob("examples/chat/*"),
            Path(__file__).resolve(),
            ROOT / "tests/test_chat_http.py",
            ROOT / "uv.lock",
        ]
        report = {
            "date_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "environment": {
                "platform": platform.platform(),
                "cpu": cpu_model,
                "allowed_cpus": sorted(os.sched_getaffinity(0)),
                "server_cpu": server_cpu,
                "client_cpus": client_cpus,
                "load_average": os.getloadavg(),
                "cpu_quota": cpu_quotas(),
                "mojo": run(["uv", "run", "--locked", "mojo", "--version"]).stdout.strip(),
                "rust": run([str(Path(cargo).with_name("rustc")), "--version"]).stdout.strip(),
            },
            "settings": {
                "trials": args.trials,
                "read_seconds": args.seconds,
                "connection_mode": args.mode,
                "seed_conversations": 30,
                "seed_bytes": len(seed),
                "seed_sha256": hashlib.sha256(seed).hexdigest(),
                "write_requests_per_trial": 48,
                "server_max_connections": 128,
                "server_requests_per_connection": 100,
                "optimization": "Mojo -O3 (default host CPU/features); Rust release opt-level=3, codegen-units=16, lto=false, incremental=false, -C target-cpu=native",
            },
            "correctness": {"contracts": checks, "byte_identical_responses": parity},
            "builds": builds,
            "runtime": records,
            "binary_bytes": {
                language: binary.stat().st_size for language, binary in binaries.items()
            },
            "source_sha256": {
                str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
                for path in sorted(sources)
            },
        }
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n")
        print(f"Saved {args.output}")
        for workload, *_ in workloads:
            medians = {
                language: statistics.median(
                    row["requests_per_second"]
                    for row in records
                    if row["language"] == language
                    and row["workload"] == workload
                    and row["concurrency"] == 8
                )
                for language in binaries
            }
            print(f"{workload}, 8 clients: {medians}")


if __name__ == "__main__":
    main()
