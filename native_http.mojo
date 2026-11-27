"""Bounded HTTP/1.1 keep-alive on a single nonblocking Mojo event loop.

Every connection owns its input/output buffers and deadlines. A partial or idle
request cannot block other sockets. Application handlers remain synchronous.
Chunked requests, TLS, and HTTP/2 are outside this local HTTP/1.1 experiment.
"""

from std.collections import Dict, Optional
from std.os import getenv
from std.time import monotonic
from web_core import MAX_BODY, Reply, Request, HttpHandler, failure, reason
from native_socket import (
    Socket,
    PollSlot,
    READABLE,
    WRITABLE,
    FAILED,
    HANGUP,
    listen,
    wait,
)

comptime MAX_HEADERS = 8192
comptime MAX_BUFFER = MAX_HEADERS + MAX_BODY + 4096


@fieldwise_init
struct Limits(Copyable, Movable):
    var idle_ms: Int
    var request_ms: Int
    var max_requests: Int
    var max_connections: Int


def setting(
    name: String, default: Int, minimum: Int, maximum: Int
) raises -> Int:
    var result = Int(getenv(name, String(default)))
    if result < minimum or result > maximum:
        raise Error("Invalid custom server setting: ", name)
    return result


def configured_limits(prefix: String = "HELPDESK") raises -> Limits:
    return Limits(
        setting(prefix + "_IDLE_TIMEOUT_MS", 5000, 100, 60000),
        setting(prefix + "_REQUEST_TIMEOUT_MS", 10000, 100, 120000),
        setting(prefix + "_MAX_REQUESTS", 100, 1, 10000),
        setting(prefix + "_MAX_CONNECTIONS", 128, 2, 4096),
    )


@fieldwise_init
struct Incoming(Movable):
    var method: String
    var target: String
    var headers: Dict[String, String]
    var body: String
    var consumed: Int
    var keep_alive: Bool


def parse_request(received: List[UInt8]) raises -> Optional[Incoming]:
    # Lossy decoding is only for locating the ASCII delimiter. Header and body
    # decoding below are strict, and buffers remain byte-indexed across reads.
    var wire = String(from_utf8_lossy=received)
    var header_end = wire.find("\r\n\r\n").or_else(-1)
    if (
        header_end < 0 and len(received) > MAX_HEADERS
    ) or header_end > MAX_HEADERS:
        raise Error("Request headers too large")
    if header_end < 0:
        return None
    var head = String(from_utf8=Span[UInt8](received)[:header_end])
    var lines = head.split("\r\n")
    var first = lines[0].split(" ")
    if len(first) != 3 or (first[2] != "HTTP/1.1" and first[2] != "HTTP/1.0"):
        raise Error("Invalid request line")
    var method = String(first[0])
    var target = String(first[1])
    if not target.startswith("/") or target.byte_length() > 2048:
        raise Error("Invalid request target")
    var headers = Dict[String, String]()
    var punctuation = "!#$%&'*+-.^_`|~"
    for i in range(1, len(lines)):
        var line = String(lines[i])
        var colon = line.find(":").or_else(-1)
        if colon <= 0:
            raise Error("Invalid header")
        var name = String(line[byte=:colon]).lower()
        for byte in name.as_bytes():
            if not (
                97 <= byte <= 122
                or 48 <= byte <= 57
                or byte in punctuation.as_bytes()
            ):
                raise Error("Invalid header name")
        if name in headers:
            raise Error("Duplicate header")
        var value = String(line[byte = colon + 1 :]).strip(" \t")
        for byte in value.as_bytes():
            if (byte < 32 and byte != 9) or byte == 127:
                raise Error("Invalid header value")
        headers[name] = String(value)
    if (
        "host" not in headers
        or "transfer-encoding" in headers
        or "expect" in headers
    ):
        raise Error(
            "Host is required; transfer coding and expect are unsupported"
        )
    var length = 0
    if "content-length" in headers:
        var text = headers["content-length"]
        if text == "":
            raise Error("Invalid content length")
        for byte in text.as_bytes():
            if byte < 48 or byte > 57:
                raise Error("Invalid content length")
            length = length * 10 + Int(byte) - 48
            if length > MAX_BODY:
                raise Error("Request body too large")
    var consumed = header_end + 4 + length
    if len(received) < consumed:
        return None
    var keep_alive = first[2] == "HTTP/1.1"
    if "connection" in headers:
        var tokens = headers["connection"].lower()
        var close = False
        for token in tokens.split(","):
            var value = token.strip()
            close = close or value == "close"
            if value == "keep-alive":
                keep_alive = True
        keep_alive = keep_alive and not close
    return Incoming(
        method,
        target,
        headers^,
        String(from_utf8=Span[UInt8](received)[header_end + 4 : consumed]),
        consumed,
        keep_alive,
    )


def serialize_reply(
    result: Reply,
    keep_alive: Bool,
    remaining: Int,
    limits: Limits,
    head_only: Bool = False,
) -> String:
    var wire = String(
        "HTTP/1.1 ",
        result.status,
        " ",
        reason(result.status),
        "\r\nContent-Type: ",
        result.content_type,
        "\r\nContent-Length: ",
        result.body.byte_length(),
        "\r\nConnection: ",
        "keep-alive" if keep_alive else "close",
        (
            "\r\nCache-Control: no-store\r\nX-Content-Type-Options:"
            " nosniff\r\nContent-Security-Policy: default-src 'self'; img-src"
            " 'self' data:; base-uri 'none'; frame-ancestors 'none';"
            " form-action 'self'\r\n"
        ),
    )
    if keep_alive:
        wire += String(
            "Keep-Alive: timeout=",
            (limits.idle_ms + 999) // 1000,
            ", max=",
            remaining,
            "\r\n",
        )
    if result.status == 405:
        wire += "Allow: GET, POST\r\n"
    if result.location != "":
        wire += "Location: " + result.location + "\r\n"
    wire += "\r\n"
    if not head_only:
        wire += result.body
    return wire


struct Connection(Movable):
    var socket: Socket
    var received: List[UInt8]
    var output: String
    var sent: Int
    var requests: Int
    var closing: Bool
    var last_activity: Int
    var request_started: Int

    def __init__(out self, var socket: Socket, now: Int):
        self.socket = socket^
        self.received = List[UInt8]()
        self.output = String()
        self.sent = 0
        self.requests = 0
        self.closing = False
        self.last_activity = now
        self.request_started = 0

    def prepare[H: HttpHandler](mut self, now: Int, limits: Limits, handler: H):
        if self.socket.fd < 0 or self.output != "" or len(self.received) == 0:
            return
        try:
            var parsed = parse_request(self.received)
            if not parsed:
                return
            var incoming = parsed.take()
            self.requests += 1
            var keep_alive = (
                incoming.keep_alive and self.requests < limits.max_requests
            )
            var content_type = String()
            var origin = String()
            if "content-type" in incoming.headers:
                content_type = incoming.headers["content-type"]
            if "origin" in incoming.headers:
                origin = incoming.headers["origin"]
            var result = handler.handle(
                Request(
                    incoming.method,
                    incoming.target,
                    incoming.body,
                    content_type,
                    incoming.headers["host"],
                    origin,
                )
            )
            self.output = serialize_reply(
                result,
                keep_alive,
                limits.max_requests - self.requests,
                limits,
                head_only=incoming.method == "HEAD",
            )
            # Retain pipelined bytes. Consume only this request, never the whole
            # recv buffer, so a body cannot swallow the next request's header.
            var remainder = List[UInt8](
                Span[UInt8](self.received)[incoming.consumed :]
            )
            self.received = remainder^
            self.request_started = now if len(self.received) > 0 else 0
            self.sent = 0
            self.closing = not keep_alive
        except error:
            var status = (
                413 if String(error) == "Request body too large" else 400
            )
            self.output = serialize_reply(
                failure(status, "The HTTP request could not be read."),
                False,
                0,
                limits,
            )
            self.sent = 0
            self.closing = True
            self.received.clear()

    def read_ready[
        H: HttpHandler
    ](mut self, now: Int, limits: Limits, handler: H):
        try:
            var buffer = List[UInt8](length=4096, fill=0)
            var count = self.socket.receive(buffer)
            if count < 0:
                return
            if count == 0:
                if len(self.received) == 0:
                    self.socket.close()
                else:
                    self.output = serialize_reply(
                        failure(400, "The HTTP request was incomplete."),
                        False,
                        0,
                        limits,
                    )
                    self.closing = True
                return
            if len(self.received) == 0 and self.request_started == 0:
                self.request_started = now
            self.last_activity = now
            self.received.extend(Span[UInt8](buffer)[:count])
            if len(self.received) > MAX_BUFFER:
                self.socket.close()
                return
            self.prepare(now, limits, handler)
        except:
            self.socket.close()

    def write_ready[
        H: HttpHandler
    ](mut self, now: Int, limits: Limits, handler: H):
        try:
            var count = self.socket.send(self.output.as_bytes()[self.sent :])
            if count < 0:
                return
            self.sent += count
            self.last_activity = now
            if self.sent == self.output.byte_length():
                self.output = String()
                self.sent = 0
                if self.closing:
                    self.socket.close()
                else:
                    self.prepare(now, limits, handler)
        except:
            self.socket.close()

    def expire(mut self, now: Int, limits: Limits):
        if now - self.last_activity >= limits.idle_ms * 1000000 or (
            self.request_started != 0
            and now - self.request_started >= limits.request_ms * 1000000
        ):
            self.socket.close()


def serve_http[
    H: HttpHandler
](port: UInt16, handler: H, limits: Limits, name: String = "Mojo app") raises:
    var listener = listen(port)
    var connections = List[Connection]()
    print(name, ": http://127.0.0.1:", port, sep="", flush=True)
    while True:
        var slots = List[PollSlot]()
        slots.append(PollSlot(listener.fd, READABLE, 0))
        for i in range(len(connections)):
            slots.append(
                PollSlot(
                    connections[i].socket.fd,
                    WRITABLE if connections[i].output != "" else READABLE,
                    0,
                )
            )
        wait(slots, 50)
        var now = Int(monotonic())
        # Process only the connections present when the poll list was built.
        for i in range(len(connections)):
            var ready = slots[i + 1].revents
            if ready & FAILED:
                connections[i].socket.close()
            elif ready & WRITABLE and connections[i].output != "":
                connections[i].write_ready(now, limits, handler)
            elif ready & (READABLE | HANGUP) and connections[i].output == "":
                connections[i].read_ready(now, limits, handler)
            connections[i].expire(now, limits)
        for i in range(len(connections) - 1, -1, -1):
            if connections[i].socket.fd < 0:
                _ = connections.pop(i)
        if slots[0].revents & READABLE:
            # Bound accept work per tick so new connections cannot starve reads.
            for _ in range(32):
                var accepted = listener.accept()
                if not accepted:
                    break
                var socket = accepted.take()
                if len(connections) < limits.max_connections:
                    connections.append(Connection(socket^, now))
                # Over-capacity sockets are closed by Socket's destructor.
