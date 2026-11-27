"""uv-based development tooling; the running web apps are native Mojo binaries."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
DEPS = ROOT / ".deps"
BUILD = ROOT / "build"
ADAPTERS = ("custom", "flare", "dodo")


@dataclass(frozen=True)
class AppSpec:
    entry: str
    binary: str
    includes: tuple[str, ...] = ()
    framework: bool = False


APPS = {
    "custom": AppSpec("examples/helpdesk_custom.mojo", "helpdesk-custom"),
    "flare": AppSpec(
        "examples/helpdesk_flare.mojo", "helpdesk-flare", (".deps/flare", ".deps/json"), True
    ),
    "dodo": AppSpec("examples/helpdesk_dodo.mojo", "helpdesk-dodo", (".deps/dodo",), True),
    "chat": AppSpec("examples/chat.mojo", "chat"),
}


def run(args: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
    return subprocess.run(args, cwd=ROOT, check=True, text=True, **kwargs)


def manifest() -> dict[str, dict[str, str]]:
    return json.loads((ROOT / "scripts/frameworks.json").read_text())


def dependencies() -> None:
    """Fetch exact upstream revisions and apply tracked compatibility patches."""
    DEPS.mkdir(exist_ok=True)
    for name, spec in manifest().items():
        checkout = DEPS / name
        if not checkout.exists():
            run(["git", "init", "--quiet", str(checkout)])
            run(["git", "-C", str(checkout), "remote", "add", "origin", spec["url"]])
            run(["git", "-C", str(checkout), "fetch", "--depth", "1", "origin", spec["revision"]])
            run(["git", "-C", str(checkout), "checkout", "--quiet", "--detach", "FETCH_HEAD"])
        head = run(
            ["git", "-C", str(checkout), "rev-parse", "HEAD"], capture_output=True
        ).stdout.strip()
        if head != spec["revision"]:
            raise RuntimeError(
                f"{checkout} has an unexpected revision; preserve local work before replacing it"
            )
        if "patch" in spec:
            patch = str(ROOT / spec["patch"])
            applied = (
                subprocess.run(
                    ["git", "-C", str(checkout), "apply", "--reverse", "--check", patch],
                    capture_output=True,
                ).returncode
                == 0
            )
            if not applied:
                run(["git", "-C", str(checkout), "apply", "--check", patch])
                run(["git", "-C", str(checkout), "apply", patch])
    native_libraries()


def native_libraries() -> None:
    """Build only wrappers needed by our uncompressed HTTP/1.1 experiment.

    uv installs Mojo; system C/C++ compilers and OpenSSL development files are
    prerequisites. No Conda/Pixi installation or environment spoofing is used.
    """
    if sys.platform != "linux":
        raise RuntimeError(
            "Framework wrapper build currently supports Linux; use custom on other supported Mojo hosts"
        )
    native = DEPS / "native"
    native.mkdir(exist_ok=True)
    for name in ("flare", "dodo"):
        base = DEPS / name / name
        wrappers = [
            (base / "tls/ffi/openssl_wrapper.cpp", "tls", True),
            (base / "http/ffi/fs_wrapper.c", "fs", False),
        ]
        if name == "dodo":
            wrappers.append((base / "utils/ffi/proc_wrapper.c", "proc", False))
        for source, label, cpp in wrappers:
            target = native / f"lib{name}_{label}.so"
            sources = list(base.rglob("*.h")) + [source]
            if target.exists() and target.stat().st_mtime >= max(
                p.stat().st_mtime for p in sources
            ):
                continue
            temporary = target.with_suffix(".so.tmp")
            args = [
                os.environ.get("CXX", "g++") if cpp else os.environ.get("CC", "gcc"),
                "-O2",
                "-fPIC",
                "-shared",
                str(source),
                "-o",
                str(temporary),
                "-Wl,-z,nodelete",
            ]
            if cpp:
                args += ["-std=c++17", "-lssl", "-lcrypto", "-ldl", "-pthread"]
            run(args)
            temporary.replace(target)


def mojo_version() -> str:
    return run(["uv", "run", "--locked", "mojo", "--version"], capture_output=True).stdout.strip()


def build(adapters: list[str], *, force: bool = False) -> None:
    BUILD.mkdir(exist_ok=True)
    if any(APPS[name].framework for name in adapters):
        dependencies()
    version = mojo_version()
    metadata_path = BUILD / "helpdesk-builds.json"
    metadata = json.loads(metadata_path.read_text()) if metadata_path.exists() else {}
    common = sorted(ROOT.glob("*.mojo"))
    for name in adapters:
        spec = APPS[name]
        entry = ROOT / spec.entry
        inputs = common + [entry, ROOT / "scripts/frameworks.json", Path(__file__)]
        inputs += sorted((ROOT / "patches").glob("*.patch"))
        digest = hashlib.sha256(version.encode())
        for path in inputs:
            digest.update(path.read_bytes())
        fingerprint = digest.hexdigest()
        binary = BUILD / spec.binary
        if (
            not force
            and binary.exists()
            and metadata.get(name, {}).get("fingerprint") == fingerprint
        ):
            print(f"{name}: build current ({version})", flush=True)
            continue
        command = ["uv", "run", "--locked", "mojo", "build", "-O3", "-I", "."]
        for include in spec.includes:
            command += ["-I", include]
        # Publish atomically: a running demo can keep using the old inode until
        # its deliberate restart, and a failed build cannot replace it.
        temporary_binary = binary.with_suffix(".next")
        command += [str(entry), "-o", str(temporary_binary)]
        print(f"Building {name} with {version}…", flush=True)
        started = time.perf_counter()
        log = BUILD / f"{name}-build.log"
        with log.open("w") as output:
            result = subprocess.run(command, cwd=ROOT, stdout=output, stderr=output)
        if result.returncode:
            print(log.read_text(), file=sys.stderr)
            raise RuntimeError(f"{name} build failed; see {log}")
        temporary_binary.replace(binary)
        metadata[name] = {
            "fingerprint": fingerprint,
            "compiler": version,
            "seconds": time.perf_counter() - started,
            "bytes": binary.stat().st_size,
            "command": command,
            "warning_count": log.read_text().count("warning:"),
        }
        metadata_path.write_text(json.dumps(metadata, indent=2) + "\n")
        print(f"{name}: built in {metadata[name]['seconds']:.2f}s", flush=True)


def runtime_environment() -> dict[str, str]:
    return {
        **os.environ,
        "FLARE_LIB_DIR": str(DEPS / "native"),
        "DODO_LIB_DIR": str(DEPS / "native"),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("deps", "build", "run"))
    parser.add_argument("adapter", nargs="?", choices=(*APPS, "all"), default="custom")
    parser.add_argument(
        "--force", action="store_true", help="Recompile even when inputs are unchanged"
    )
    args = parser.parse_args()
    if args.action == "deps":
        dependencies()
        return
    adapters = list(ADAPTERS) if args.adapter == "all" else [args.adapter]
    build(adapters, force=args.force)
    if args.action == "run":
        if args.adapter == "all":
            parser.error("Choose an app to run a server")
        os.chdir(ROOT)
        os.execve(
            str(BUILD / APPS[args.adapter].binary),
            [APPS[args.adapter].binary],
            runtime_environment(),
        )


if __name__ == "__main__":
    main()
