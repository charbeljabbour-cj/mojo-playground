"""External tests for the second Mojo app, isolated from demo user data."""

from __future__ import annotations

import argparse
import http.client
import json
import os
import socket
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import urlencode

ROOT = Path(__file__).resolve().parents[1]


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--binary", type=Path, default=ROOT / "build/chat")
    binary = parser.parse_args().binary.resolve()
    checks: list[str] = []

    def check(name: str, condition: bool) -> None:
        if not condition:
            raise AssertionError(name)
        checks.append(name)

    with tempfile.TemporaryDirectory(prefix="mojo-chat-test-") as temporary:
        directory = Path(temporary)
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            port = probe.getsockname()[1]
        env = {**os.environ, "CHAT_PORT": str(port), "CHAT_DATA_DIR": temporary}
        with (directory / "server.log").open("ab") as log:

            def request(
                method: str,
                path: str,
                fields: dict[str, str] | None = None,
                *,
                raw: bytes | None = None,
                headers: dict[str, str] | None = None,
            ) -> tuple[int, dict[str, str], bytes]:
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                outgoing = {"Connection": "close", **(headers or {})}
                if fields is not None:
                    raw = urlencode(fields).encode()
                    outgoing["Content-Type"] = "application/x-www-form-urlencoded"
                try:
                    conn.request(method, path, body=raw, headers=outgoing)
                    response = conn.getresponse()
                    return response.status, dict(response.getheaders()), response.read()
                finally:
                    conn.close()

            def start() -> subprocess.Popen[bytes]:
                process = subprocess.Popen([str(binary)], cwd=ROOT, env=env, stdout=log, stderr=log)
                deadline = time.monotonic() + 5
                while time.monotonic() < deadline:
                    if process.poll() is not None:
                        raise RuntimeError((directory / "server.log").read_text())
                    try:
                        if request("GET", "/health")[0] == 200:
                            return process
                    except OSError:
                        time.sleep(0.02)
                process.kill()
                process.wait()
                raise RuntimeError("Chat server failed to start")

            process = start()
            try:
                code, headers, page = request("GET", "/")
                check("landing page", code == 200 and b"Where should we start?" in page)
                check(
                    "honest demo labeling",
                    b"No AI model is connected" in page and b"Local demo" in page,
                )
                check(
                    "external script and stylesheet",
                    b'src="/chat.js"' in page and b'href="/chat.css"' in page,
                )
                check("CSP", "default-src 'self'" in headers["Content-Security-Policy"])
                check(
                    "stylesheet",
                    request("GET", "/chat.css")[1]["Content-Type"].startswith("text/css"),
                )
                check(
                    "javascript",
                    request("GET", "/chat.js")[1]["Content-Type"].startswith("text/javascript"),
                )
                check("empty history", json.loads(request("GET", "/api/conversations")[2]) == [])
                code, _, body = request(
                    "POST",
                    "/api/messages",
                    {"message": 'Hello café 🦉 <script>alert("x")</script>'},
                )
                conversation = json.loads(body)
                check("create conversation", code == 200 and conversation["id"] == 1)
                check(
                    "message roundtrip",
                    conversation["messages"][0]["content"]
                    == 'Hello café 🦉 <script>alert("x")</script>',
                )
                check(
                    "demo response",
                    conversation["responder"] == "demo"
                    and "local demo" in conversation["messages"][1]["content"].lower(),
                )
                check(
                    "HTML escaping",
                    b"&lt;script&gt;" in request("GET", "/c/1")[2]
                    and b"<script>alert" not in request("GET", "/c/1")[2],
                )
                code, _, body = request(
                    "POST", "/api/messages", {"id": "1", "message": "A follow-up"}
                )
                check("append messages", code == 200 and len(json.loads(body)["messages"]) == 4)
                code, _, body = request(
                    "POST", "/api/conversations/1/rename", {"title": "My conversation"}
                )
                check("rename", code == 200 and json.loads(body)[0]["title"] == "My conversation")
                check("renamed page title", b"My conversation" in request("GET", "/c/1")[2])
                request("POST", "/api/conversations/1/rename", {"title": "{{TITLE}} {{CONTENT}}"})
                check(
                    "template markers in user text stay literal",
                    b"{{TITLE}} {{CONTENT}}" in request("GET", "/c/1")[2],
                )
                check(
                    "blank message validation",
                    request("POST", "/api/messages", {"message": " "})[0] == 400,
                )
                check(
                    "message size validation",
                    request("POST", "/api/messages", {"message": "a" * 8001})[0] == 400,
                )
                check(
                    "invalid rename",
                    request("POST", "/api/conversations/1/rename", {"title": " "})[0] == 400,
                )
                check("unknown conversation", request("GET", "/api/conversations/999")[0] == 404)
                check(
                    "unknown conversation send",
                    request("POST", "/api/messages", {"id": "999", "message": "Hi"})[0] == 404,
                )
                check(
                    "origin guard",
                    request(
                        "POST",
                        "/api/messages",
                        {"message": "Hi"},
                        headers={"Origin": "https://example.invalid"},
                    )[0]
                    == 403,
                )
                check(
                    "host guard", request("GET", "/", headers={"Host": "example.invalid"})[0] == 403
                )
                check(
                    "content type guard",
                    request(
                        "POST",
                        "/api/messages",
                        raw=b"{}",
                        headers={"Content-Type": "application/json"},
                    )[0]
                    == 415,
                )
                check(
                    "form decode validation",
                    request(
                        "POST",
                        "/api/messages",
                        raw=b"message=%GG",
                        headers={"Content-Type": "application/x-www-form-urlencoded"},
                    )[0]
                    == 400,
                )
                code, headers, _ = request(
                    "POST", "/messages", {"message": "Help me plan a productive week"}
                )
                check("HTML form fallback", code == 303 and headers["Location"] == "/c/2")
                check("preset reply", b"Monday" in request("GET", "/api/conversations/2")[2])
                with ThreadPoolExecutor(max_workers=6) as pool:
                    replies = list(
                        pool.map(
                            lambda i: request(
                                "POST", "/api/messages", {"message": f"Concurrent chat {i}"}
                            ),
                            range(6),
                        )
                    )
                check("concurrent requests", all(reply[0] == 200 for reply in replies))
                history = json.loads(request("GET", "/api/conversations")[2])
                check(
                    "unique saved IDs",
                    len(history) == 8 and len({item["id"] for item in history}) == 8,
                )
                snapshot = request("GET", "/api/conversations/1")[2]
                process.terminate()
                process.wait(timeout=3)
                process = start()
                check("restart persistence", request("GET", "/api/conversations/1")[2] == snapshot)
                with socket.create_connection(("127.0.0.1", port), timeout=2):
                    check("idle client does not block", request("GET", "/health")[0] == 200)
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=2)
                try:
                    conn.request("GET", "/health")
                    response = conn.getresponse()
                    response.read()
                    original = conn.sock
                    conn.request("GET", "/api/conversations")
                    reused = conn.sock is original
                    response = conn.getresponse()
                    response.read()
                    check("shared keep-alive", reused and response.status == 200)
                finally:
                    conn.close()
                temporary_file = directory / "conversations.db.tmp"
                temporary_file.mkdir()
                try:
                    check(
                        "storage failure is not success",
                        request(
                            "POST", "/api/messages", {"id": "1", "message": "Must not be saved"}
                        )[0]
                        == 500,
                    )
                    check(
                        "failed write preserves messages",
                        request("GET", "/api/conversations/1")[2] == snapshot,
                    )
                finally:
                    temporary_file.rmdir()
                check("delete", request("POST", "/api/conversations/1/delete", {})[0] == 200)
                check(
                    "deleted conversation is absent",
                    request("GET", "/api/conversations/1")[0] == 404,
                )
                for item in history:
                    if item["id"] != 1:
                        request("POST", f"/api/conversations/{item['id']}/delete", {})
                new_id = json.loads(
                    request("POST", "/api/messages", {"message": "New after deletes"})[2]
                )["id"]
                check("IDs are not reused after delete", new_id == 9)
                check(
                    "app uses no helpdesk imports",
                    all(
                        "from helpdesk" not in path.read_text()
                        for path in [
                            ROOT / "chat_app.mojo",
                            ROOT / "chat_model.mojo",
                            ROOT / "chat_views.mojo",
                            ROOT / "native_http.mojo",
                            ROOT / "web_core.mojo",
                            ROOT / "web_forms.mojo",
                        ]
                    ),
                )
            finally:
                process.terminate()
                process.wait(timeout=3)
    print(f"Chat: {len(checks)} HTTP/application checks passed.")


if __name__ == "__main__":
    main()
