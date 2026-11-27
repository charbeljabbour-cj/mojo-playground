"""Black-box contract tests and a small client-limited loopback comparison.

Run with uv. Python is only the external test/load client; servers are native
Mojo executables. Every adapter gets its own temporary data directory.
"""

from __future__ import annotations

import argparse
import hashlib
import http.client
import json
import os
import platform
import socket
import statistics
import subprocess
import tempfile
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import Any
from urllib.parse import urlencode

ROOT = Path(__file__).resolve().parents[1]
ADAPTERS = ("custom", "flare", "dodo")


@dataclass
class Response:
    status: int
    headers: dict[str, str]
    body: bytes

    def json(self) -> Any:
        return json.loads(self.body)


class Server:
    def __init__(self, adapter: str, directory: Path, settings: dict[str, str] | None = None):
        self.adapter = adapter
        self.directory = directory
        self.directory.mkdir(parents=True)
        self.settings = settings or {}
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            self.port = probe.getsockname()[1]
        self.process: subprocess.Popen[bytes] | None = None
        self.log = (directory / "server.log").open("ab")
        try:
            self.start()
        except BaseException:
            self.close()
            raise

    def start(self) -> None:
        env = {
            **os.environ,
            "HELPDESK_PORT": str(self.port),
            "HELPDESK_DATA_DIR": str(self.directory),
            "FLARE_LIB_DIR": str(ROOT / ".deps/native"),
            "DODO_LIB_DIR": str(ROOT / ".deps/native"),
            **self.settings,
        }
        self.process = subprocess.Popen(
            [str(ROOT / f"build/helpdesk-{self.adapter}")],
            cwd=ROOT,
            env=env,
            stdout=self.log,
            stderr=self.log,
        )
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            if self.process.poll() is not None:
                raise RuntimeError((self.directory / "server.log").read_text())
            try:
                if self.request("GET", "/health").status == 200:
                    return
            except OSError:
                time.sleep(0.02)
        self.stop()
        raise RuntimeError(f"{self.adapter} failed to start")

    def stop(self) -> None:
        if self.process is not None:
            self.process.terminate()
            try:
                self.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
            self.process = None

    def close(self) -> None:
        self.stop()
        self.log.close()

    def request(
        self,
        method: str,
        path: str,
        fields: dict[str, str] | None = None,
        *,
        body: bytes | None = None,
        headers: dict[str, str] | None = None,
    ) -> Response:
        request_headers = {"Connection": "close"}
        if fields is not None:
            body = urlencode(fields).encode()
            request_headers["Content-Type"] = "application/x-www-form-urlencoded"
        request_headers.update(headers or {})
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.request(method, path, body=body, headers=request_headers)
            response = conn.getresponse()
            return Response(
                response.status, {k.lower(): v for k, v in response.getheaders()}, response.read()
            )
        finally:
            conn.close()

    def raw(self, chunks: list[bytes]) -> bytes:
        with socket.create_connection(("127.0.0.1", self.port), timeout=5) as conn:
            for chunk in chunks:
                conn.sendall(chunk)
                if len(chunks) > 1:
                    time.sleep(0.01)
            result = bytearray()
            while True:
                data = conn.recv(65536)
                if not data:
                    break
                result.extend(data)
            return bytes(result)


def ticket(title: str = "VPN issue") -> dict[str, str]:
    return {
        "title": title,
        "requester": "Alex",
        "description": "Cannot connect\nTried restarting.",
        "category": "Network",
        "priority": "High",
    }


def functional(server: Server) -> dict[str, Any]:
    checks: list[str] = []

    def check(name: str, condition: bool) -> None:
        if not condition:
            raise AssertionError(f"{server.adapter}: {name}")
        checks.append(name)

    check("empty storage", server.request("GET", "/api/tickets").json() == [])
    check("HTML form", b'action="/tickets"' in server.request("GET", "/tickets/new").body)
    check(
        "CSS served",
        server.request("GET", "/style.css").headers["content-type"].startswith("text/css"),
    )
    data = ticket('Café <script>alert("x")</script> & VPN')
    result = server.request("POST", "/tickets", data)
    check(
        "create and redirect",
        result.status == 303 and result.headers.get("location") == "/tickets/1",
    )
    item = server.request("GET", "/api/tickets").json()[0]
    check(
        "UTF-8 and form round trip",
        item["title"] == data["title"] and item["description"] == data["description"],
    )
    detail = server.request("GET", "/tickets/1")
    check(
        "escaped ticket rendering",
        b"&lt;script&gt;" in detail.body and b"<script>" not in detail.body,
    )
    check(
        "search",
        len(server.request("GET", "/api/tickets?q=" + urlencode({"q": "CAFÉ"})[2:]).json()) == 1,
    )
    check("empty filter", server.request("GET", "/api/tickets?status=Resolved").json() == [])
    update = {"status": "In progress", "priority": "Urgent", "assignee": "Sam"}
    check("update ticket", server.request("POST", "/tickets/1", update).status == 303)
    item = server.request("GET", "/api/tickets").json()[0]
    check(
        "saved status priority assignee", all(item[key] == value for key, value in update.items())
    )
    check(
        "reply",
        server.request(
            "POST", "/tickets/1/comments", {"author": "Sam", "body": "Checking <now> & mañana"}
        ).status
        == 303,
    )
    check(
        "reply persisted",
        server.request("GET", "/api/tickets").json()[0]["comments"]
        == [{"author": "Sam", "body": "Checking <now> & mañana"}],
    )
    bad_update = {"status": "Invalid", "priority": "Low", "assignee": "Wrong"}
    check("reject invalid status", server.request("POST", "/tickets/1", bad_update).status == 400)
    check(
        "invalid update leaves ticket intact",
        server.request("GET", "/api/tickets").json()[0]["priority"] == "Urgent",
    )
    check("reject blank ticket", server.request("POST", "/tickets", {"title": " "}).status == 400)
    check(
        "reject malformed encoding",
        server.request(
            "POST",
            "/tickets",
            body=b"title=%GG",
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        ).status
        == 400,
    )
    check(
        "reject duplicate field",
        server.request(
            "POST",
            "/tickets",
            body=b"title=A&title=B",
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        ).status
        == 400,
    )
    check(
        "reject oversized body",
        server.request(
            "POST",
            "/tickets",
            body=b"a" * 32769,
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        ).status
        == 413,
    )
    check(
        "reject JSON form mutation",
        server.request(
            "POST", "/tickets", body=b"{}", headers={"Content-Type": "application/json"}
        ).status
        == 415,
    )
    check(
        "reject foreign origin",
        server.request(
            "POST", "/tickets", ticket(), headers={"Origin": "https://example.invalid"}
        ).status
        == 403,
    )
    check(
        "reject foreign host",
        server.request("GET", "/", headers={"Host": "example.invalid"}).status == 403,
    )
    check("unknown ticket", server.request("GET", "/tickets/99999").status == 404)
    check("unknown route", server.request("GET", "/does-not-exist").status == 404)
    check("unsupported method", server.request("DELETE", "/tickets/1").status == 405)
    update = {"status": "Resolved", "priority": "Normal", "assignee": ""}
    check("resolve and clear assignee", server.request("POST", "/tickets/1", update).status == 303)
    check("resolved filter", len(server.request("GET", "/api/tickets?status=Resolved").json()) == 1)
    with ThreadPoolExecutor(max_workers=8) as pool:
        responses = list(
            pool.map(
                lambda i: server.request("POST", "/tickets", ticket(f"Concurrent ticket {i}")),
                range(8),
            )
        )
    check("concurrent writes", all(r.status == 303 for r in responses))
    items = server.request("GET", "/api/tickets").json()
    check(
        "no lost writes or duplicate IDs",
        len(items) == 9 and len({item["id"] for item in items}) == 9,
    )
    snapshot = server.request("GET", "/api/tickets").body
    server.stop()
    server.start()
    check("restart persistence", server.request("GET", "/api/tickets").body == snapshot)
    temporary = server.directory / "tickets.db.tmp"
    temporary.mkdir()
    try:
        failed = server.request("POST", "/tickets", ticket("Must not be saved"))
        check("storage failure returns 500", failed.status == 500)
        check(
            "storage failure preserves original data",
            server.request("GET", "/api/tickets").body == snapshot,
        )
    finally:
        temporary.rmdir()
    host = f"127.0.0.1:{server.port}".encode()
    raw = server.raw(
        [
            b"POST /tickets HTTP/1.1\r\nHost: "
            + host
            + b"\r\nConnection: close\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\nx"
        ]
    )
    check("ambiguous HTTP framing rejected", raw.startswith(b"HTTP/1.1 400"))
    # Split the encoded form over separate TCP reads; UTF-8 must round-trip.
    encoded = urlencode(ticket("Fragmented café")).encode()
    header = (
        b"POST /tickets HTTP/1.1\r\nHost: "
        + host
        + b"\r\nConnection: close\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: "
        + str(len(encoded)).encode()
        + b"\r\n\r\n"
    )
    raw = server.raw([header + encoded[:13], encoded[13:]])
    check("fragmented request", raw.startswith(b"HTTP/1.1 303"))
    # Reset to identical deterministic data for byte-for-byte payload checks and benchmarks.
    server.stop()
    (server.directory / "tickets.db").write_text("")
    server.start()
    for i in range(30):
        result = server.request("POST", "/tickets", ticket(f"Support request {i + 1}"))
        if result.status != 303:
            raise AssertionError(f"{server.adapter}: benchmark seed failed")
    payloads = {
        path: hashlib.sha256(server.request("GET", path).body).hexdigest()
        for path in ("/", "/api/tickets", "/tickets/1", "/style.css")
    }
    return {"checks_passed": len(checks), "checks": checks, "payload_sha256": payloads}


def benchmark(
    server: Server, path: str, count: int, concurrency: int, *, keep_alive: bool = False
) -> dict[str, float | int]:
    for _ in range(10):
        if server.request("GET", path).status != 200:
            raise AssertionError("Warmup failed")

    local = threading.local()
    connections: list[http.client.HTTPConnection] = []

    def request(_: int) -> float:
        started = time.perf_counter()
        if keep_alive:
            connection = getattr(local, "connection", None)
            if not isinstance(connection, http.client.HTTPConnection):
                connection = http.client.HTTPConnection("127.0.0.1", server.port, timeout=5)
                local.connection = connection
                connections.append(connection)
            connection.request("GET", path)
            response = connection.getresponse()
            response.read()
            status = response.status
        else:
            status = server.request("GET", path).status
        if status != 200:
            raise AssertionError("Benchmark response failed")
        return (time.perf_counter() - started) * 1000

    try:
        with ThreadPoolExecutor(max_workers=concurrency) as pool:
            started = time.perf_counter()
            latencies = list(pool.map(request, range(count)))
            elapsed = time.perf_counter() - started
    finally:
        for connection in connections:
            connection.close()
    ordered = sorted(latencies)
    return {
        "requests": count,
        "concurrency": concurrency,
        "seconds": elapsed,
        "requests_per_second": count / elapsed,
        "p50_ms": statistics.median(latencies),
        "p95_ms": ordered[max(0, int(len(ordered) * 0.95) - 1)],
    }


def memory_kib(server: Server) -> int | None:
    if server.process is None:
        return None
    path = Path(f"/proc/{server.process.pid}/status")
    if not path.exists():
        return None
    for line in path.read_text().splitlines():
        if line.startswith("VmRSS:"):
            return int(line.split()[1])
    return None


def protocol_probes(server: Server) -> dict[str, bool]:
    """Observe two transport differences without treating them as app failures."""
    conn = http.client.HTTPConnection("127.0.0.1", server.port, timeout=3)
    keep_alive = False
    try:
        conn.request("GET", "/health", headers={"Connection": "keep-alive"})
        first = conn.getresponse()
        first.read()
        original_socket = conn.sock
        if not first.will_close and original_socket is not None:
            conn.request("GET", "/health", headers={"Connection": "close"})
            same_socket = conn.sock is original_socket
            second = conn.getresponse()
            second.read()
            keep_alive = second.status == 200 and same_socket
    finally:
        conn.close()
    with socket.create_connection(("127.0.0.1", server.port), timeout=3) as idle:
        time.sleep(0.05)  # Give the server a chance to accept the idle socket.
        with socket.create_connection(("127.0.0.1", server.port), timeout=3) as active:
            active.sendall(
                f"GET /health HTTP/1.1\r\nHost: 127.0.0.1:{server.port}\r\nConnection: close\r\n\r\n".encode()
            )
            active.settimeout(0.3)
            try:
                responsive = active.recv(4096).startswith(b"HTTP/1.1 200")
            except TimeoutError:
                responsive = False
            idle.close()
            active.settimeout(3)
            while active.recv(4096):
                pass
    return {"keep_alive": keep_alive, "responds_with_idle_client_within_300ms": responsive}


def custom_transport_checks(directory: Path) -> dict[str, Any]:
    """Regressions for persistence, pipelining, deadlines, and socket isolation."""
    server = Server(
        "custom",
        directory,
        {
            "HELPDESK_IDLE_TIMEOUT_MS": "300",
            "HELPDESK_REQUEST_TIMEOUT_MS": "650",
            "HELPDESK_MAX_REQUESTS": "3",
            "HELPDESK_MAX_CONNECTIONS": "8",
        },
    )
    checks: list[str] = []

    def check(name: str, condition: bool) -> None:
        if not condition:
            raise AssertionError(f"custom transport: {name}")
        checks.append(name)

    host = f"Host: 127.0.0.1:{server.port}\r\n".encode()

    def request(path: str = "/health", connection: str = "", version: str = "HTTP/1.1") -> bytes:
        return (
            f"GET {path} {version}\r\n".encode()
            + host
            + (f"Connection: {connection}\r\n".encode() if connection else b"")
            + b"\r\n"
        )

    def responses(wire: bytes, *, head_first: bool = False) -> list[Response]:
        parsed: list[Response] = []
        while wire:
            header, separator, tail = wire.partition(b"\r\n\r\n")
            if not separator:
                raise AssertionError("Truncated response header")
            lines = header.split(b"\r\n")
            status = int(lines[0].split()[1])
            headers = {
                k.decode().lower(): v.decode().strip()
                for k, v in (line.split(b":", 1) for line in lines[1:])
            }
            length = 0 if head_first and not parsed else int(headers["content-length"])
            if len(tail) < length:
                raise AssertionError("Truncated response body")
            parsed.append(Response(status, headers, tail[:length]))
            wire = tail[length:]
        return parsed

    try:
        conn = http.client.HTTPConnection("127.0.0.1", server.port, timeout=2)
        try:
            original_socket = None
            for index in range(3):
                conn.request("GET", "/health")
                if index:
                    check(f"same TCP socket for request {index + 1}", conn.sock is original_socket)
                response = conn.getresponse()
                check(
                    f"keep-alive response {index + 1}",
                    response.status == 200 and json.loads(response.read()) == {"status": "ok"},
                )
                if index == 0:
                    original_socket = conn.sock
                check(
                    f"connection policy for request {index + 1}",
                    response.will_close == (index == 2),
                )
        finally:
            conn.close()
        parsed = responses(server.raw([request() + request(connection="close")]))
        check(
            "two pipelined responses retain boundaries",
            len(parsed) == 2 and all(r.json() == {"status": "ok"} for r in parsed),
        )
        parsed = responses(server.raw([request() * 4]))
        check(
            "request limit closes without processing extra pipeline",
            len(parsed) == 3 and parsed[-1].headers["connection"] == "close",
        )
        body = b"x=" + "café".encode()
        header = (
            b"POST /does-not-exist HTTP/1.1\r\n"
            + host
            + b"Content-Type: application/x-www-form-urlencoded\r\nContent-Length: "
            + str(len(body)).encode()
            + b"\r\n\r\n"
        )
        parsed = responses(
            server.raw([header + body[:-1], body[-1:] + request(connection="close")])
        )
        check(
            "split UTF-8 body followed by pipelined request",
            [r.status for r in parsed] == [404, 200],
        )
        parsed = responses(server.raw([request(connection="keep-alive, close") + request()]))
        check(
            "close token wins over keep-alive",
            len(parsed) == 1 and parsed[0].headers["connection"] == "close",
        )
        parsed = responses(server.raw([request(version="HTTP/1.0") + request()]))
        check("HTTP/1.0 closes by default", len(parsed) == 1)
        parsed = responses(
            server.raw(
                [request(version="HTTP/1.0", connection="keep-alive") + request(connection="close")]
            )
        )
        check("HTTP/1.0 keep-alive opt-in", len(parsed) == 2)
        wire = b"HEAD /health HTTP/1.1\r\n" + host + b"\r\n" + request(connection="close")
        parsed = responses(server.raw([wire]), head_first=True)
        check("HEAD has no body to corrupt next response", [r.status for r in parsed] == [405, 200])
        malformed = (
            b"POST /tickets HTTP/1.1\r\n"
            + host
            + b"Content-Length: 1\r\nContent-Length: 2\r\n\r\nx"
        )
        parsed = responses(server.raw([malformed + request()]))
        check(
            "framing error closes and discards pipeline",
            len(parsed) == 1
            and parsed[0].status == 400
            and parsed[0].headers["connection"] == "close",
        )
        with ExitStack() as stack:
            idle = [
                stack.enter_context(socket.create_connection(("127.0.0.1", server.port), timeout=2))
                for _ in range(4)
            ]
            idle[0].sendall(b"GET /health HTTP/1.1\r\nHost:")
            started = time.monotonic()
            response = server.request("GET", "/health")
            check(
                "four idle/partial clients do not block another",
                response.status == 200 and time.monotonic() - started < 0.25,
            )
            idle[1].settimeout(1.5)
            check("idle connection expires", idle[1].recv(1) == b"")
        with socket.create_connection(("127.0.0.1", server.port), timeout=2) as slow:
            slow.settimeout(0.02)
            slow.sendall(b"GET /health HTTP/1.1\r\nX-Test: ")
            started = time.monotonic()
            expired = False
            while time.monotonic() - started < 1.2:
                try:
                    slow.sendall(b"x")
                    if slow.recv(1) == b"":
                        expired = True
                        break
                except TimeoutError:
                    pass
                except (BrokenPipeError, ConnectionResetError):
                    expired = True
                    break
                time.sleep(0.04)
            check(
                "absolute request deadline defeats continuous drips",
                expired and time.monotonic() - started < 1.0,
            )
        with ExitStack() as stack:
            for _ in range(8):
                stack.enter_context(socket.create_connection(("127.0.0.1", server.port), timeout=2))
            time.sleep(0.03)
            with socket.create_connection(("127.0.0.1", server.port), timeout=2) as extra:
                extra.sendall(request(connection="close"))
                try:
                    refused = extra.recv(1) == b""
                except ConnectionResetError:
                    refused = True
                check("connection cap is enforced", refused)
        check(
            "server recovers after idle clients disconnect",
            server.request("GET", "/health").status == 200,
        )
        # Exercise reset/disconnect while responses may still be queued.
        for _ in range(20):
            with socket.create_connection(("127.0.0.1", server.port), timeout=2) as abandoned:
                abandoned.sendall(request("/"))
        check(
            "abandoned responses do not kill the server",
            server.request("GET", "/health").status == 200,
        )
        return {"checks_passed": len(checks), "checks": checks}
    finally:
        server.close()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--functional-only", action="store_true")
    parser.add_argument("--adapters", nargs="+", choices=ADAPTERS, default=["custom"])
    parser.add_argument("--requests", type=int, default=1000)
    parser.add_argument("--trials", type=int, default=3)
    parser.add_argument("--output", type=Path, default=ROOT / "build/helpdesk-comparison.json")
    args = parser.parse_args()
    adapters = tuple(dict.fromkeys(args.adapters))
    if args.requests < 20 or args.trials < 1:
        parser.error("Use at least 20 requests and one trial")
    result: dict[str, Any] = {
        "timestamp_utc": datetime.now(UTC).isoformat(),
        "platform": platform.platform(),
        "cpu_count": os.cpu_count(),
        "compiler": subprocess.check_output(
            ["uv", "run", "--locked", "mojo", "--version"], text=True
        ).strip(),
        "method": "Compiled -O3 binaries; one worker; loopback; fresh connections and per-client keep-alive; default connection limits; 30 tickets; 10 warmups; rotated trial order; Python stdlib load client; shared server",
        "adapters": {},
    }
    with tempfile.TemporaryDirectory(prefix="mojo-helpdesk-") as temporary, ExitStack() as stack:
        servers: dict[str, Server] = {}
        for name in adapters:
            server = Server(name, Path(temporary) / name)
            stack.callback(server.close)
            servers[name] = server
            result["adapters"][name] = functional(server)
            probes = protocol_probes(server)
            if not all(probes.values()):
                raise AssertionError(f"{name}: keep-alive/idle-client regression: {probes}")
            result["adapters"][name]["protocol_probes"] = probes
            print(
                f"{name}: {result['adapters'][name]['checks_passed']} contract checks passed",
                flush=True,
            )
        baseline = result["adapters"][adapters[0]]["payload_sha256"]
        for name in adapters:
            if result["adapters"][name]["payload_sha256"] != baseline:
                raise AssertionError(f"{name}: shared pages/API differ from {adapters[0]}")
        if len(adapters) > 1:
            print(
                "All four shared HTML/CSS/API payloads are byte-identical across selected adapters.",
                flush=True,
            )
        if "custom" in adapters:
            result["custom_transport"] = custom_transport_checks(
                Path(temporary) / "custom-transport"
            )
            print(
                f"Custom transport: {result['custom_transport']['checks_passed']} additional regression checks passed.",
                flush=True,
            )
        if not args.functional_only:
            for name in adapters:
                result["adapters"][name]["benchmarks"] = {}
            for path, label, keep_alive in (
                ("/health", "health", False),
                ("/", "dashboard", False),
                ("/health", "health_keepalive", True),
                ("/", "dashboard_keepalive", True),
            ):
                for concurrency in (1, 8):
                    scenario = f"{label}_c{concurrency}"
                    samples: dict[str, list[dict[str, float | int]]] = {
                        name: [] for name in adapters
                    }
                    for trial in range(args.trials):
                        offset = trial % len(adapters)
                        order = adapters[offset:] + adapters[:offset]
                        for name in order:
                            sample = benchmark(
                                servers[name],
                                path,
                                args.requests,
                                concurrency,
                                keep_alive=keep_alive,
                            )
                            samples[name].append(sample)
                            print(
                                f"{scenario} trial {trial + 1} {name}: {sample['requests_per_second']:.0f} req/s",
                                flush=True,
                            )
                    for name in adapters:
                        result["adapters"][name]["benchmarks"][scenario] = {
                            "median_requests_per_second": statistics.median(
                                s["requests_per_second"] for s in samples[name]
                            ),
                            "median_p50_ms": statistics.median(s["p50_ms"] for s in samples[name]),
                            "median_p95_ms": statistics.median(s["p95_ms"] for s in samples[name]),
                            "trials": samples[name],
                        }
            for name in adapters:
                result["adapters"][name]["rss_kib_after_benchmark"] = memory_kib(servers[name])
    build_info = ROOT / "build/helpdesk-builds.json"
    if build_info.exists():
        result["builds"] = {
            name: info
            for name, info in json.loads(build_info.read_text()).items()
            if name in adapters
        }
    frameworks = json.loads((ROOT / "scripts/frameworks.json").read_text())
    result["frameworks"] = {
        name: info
        for name, info in frameworks.items()
        if name in adapters or (name == "json" and "flare" in adapters)
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(f"Saved {args.output}")


if __name__ == "__main__":
    main()
