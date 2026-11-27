//! Single-threaded Linux poll loop matching the Mojo transport's limits.
use crate::model::Result;
use std::{
    collections::BTreeMap,
    io::{self, Read, Write},
    net::{TcpListener, TcpStream},
    os::fd::AsRawFd,
    time::{Duration, Instant},
};
#[repr(C)]
struct PollSlot {
    fd: i32,
    events: i16,
    revents: i16,
}
unsafe extern "C" {
    fn poll(fds: *mut PollSlot, count: usize, timeout: i32) -> i32;
}
const READ: i16 = 1;
const WRITE: i16 = 4;
const FAILED: i16 = 8 | 32;
const HANGUP: i16 = 16;
pub struct Request {
    pub method: String,
    pub target: String,
    pub headers: BTreeMap<String, String>,
    pub body: String,
}
impl Request {
    pub fn header(&self, key: &str) -> &str {
        self.headers.get(key).map(String::as_str).unwrap_or("")
    }
}
pub struct Reply {
    pub status: u16,
    pub body: String,
    pub content_type: &'static str,
    pub location: String,
}
impl Reply {
    pub fn text(status: u16, body: &str) -> Self {
        Self {
            status,
            body: body.into(),
            content_type: "text/plain; charset=utf-8",
            location: String::new(),
        }
    }
    pub fn json(status: u16, body: String) -> Self {
        Self {
            status,
            body,
            content_type: "application/json",
            location: String::new(),
        }
    }
    pub fn html(body: String) -> Self {
        Self {
            status: 200,
            body,
            content_type: "text/html; charset=utf-8",
            location: String::new(),
        }
    }
}
struct Parsed {
    request: Request,
    consumed: usize,
    keep_alive: bool,
}
fn parse(received: &[u8]) -> Result<Option<Parsed>> {
    let end = received.windows(4).position(|bytes| bytes == b"\r\n\r\n");
    if end.is_none() && received.len() > 8192 || end.is_some_and(|n| n > 8192) {
        return Err("Request headers too large".into());
    }
    let Some(end) = end else {
        return Ok(None);
    };
    let head = std::str::from_utf8(&received[..end]).map_err(|_| "Invalid UTF-8")?;
    let mut lines = head.split("\r\n");
    let first: Vec<_> = lines.next().unwrap_or("").split(' ').collect();
    if first.len() != 3 || (first[2] != "HTTP/1.1" && first[2] != "HTTP/1.0") {
        return Err("Invalid request line".into());
    }
    if !first[1].starts_with('/') || first[1].len() > 2048 {
        return Err("Invalid request target".into());
    }
    let mut headers = BTreeMap::new();
    for line in lines {
        let (key, value) = line.split_once(':').ok_or("Invalid header")?;
        let key = key.to_lowercase();
        if key.is_empty()
            || key.bytes().any(|b| {
                !b.is_ascii_lowercase() && !b.is_ascii_digit() && !b"!#$%&'*+-.^_`|~".contains(&b)
            })
        {
            return Err("Invalid header name".into());
        }
        let value = value.trim_matches([' ', '\t']);
        if value.bytes().any(|b| b < 32 && b != 9 || b == 127) {
            return Err("Invalid header value".into());
        }
        if headers.insert(key, value.to_string()).is_some() {
            return Err("Duplicate header".into());
        }
    }
    if !headers.contains_key("host")
        || headers.contains_key("transfer-encoding")
        || headers.contains_key("expect")
    {
        return Err("Unsupported framing".into());
    }
    let mut length = 0;
    if let Some(text) = headers.get("content-length") {
        if text.is_empty() {
            return Err("Invalid content length".into());
        }
        for b in text.bytes() {
            if !b.is_ascii_digit() {
                return Err("Invalid content length".into());
            }
            length = length * 10 + (b - b'0') as usize;
            if length > 32768 {
                return Err("Request body too large".into());
            }
        }
    }
    let consumed = end + 4 + length;
    if received.len() < consumed {
        return Ok(None);
    }
    let mut keep_alive = first[2] == "HTTP/1.1";
    if let Some(connection) = headers.get("connection") {
        let tokens = connection.to_lowercase();
        let tokens: Vec<_> = tokens.split(',').map(str::trim).collect();
        if tokens.contains(&"keep-alive") {
            keep_alive = true;
        }
        if tokens.contains(&"close") {
            keep_alive = false;
        }
    }
    let body =
        String::from_utf8(received[end + 4..consumed].to_vec()).map_err(|_| "Invalid UTF-8")?;
    Ok(Some(Parsed {
        request: Request {
            method: first[0].into(),
            target: first[1].into(),
            headers,
            body,
        },
        consumed,
        keep_alive,
    }))
}
fn reason(status: u16) -> &'static str {
    match status {
        200 => "OK",
        201 => "Created",
        303 => "See Other",
        400 => "Bad Request",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        409 => "Conflict",
        413 => "Content Too Large",
        415 => "Unsupported Media Type",
        _ => "Internal Server Error",
    }
}
fn serialize(
    reply: Reply,
    keep_alive: bool,
    remaining: usize,
    idle_ms: u64,
    head: bool,
) -> Vec<u8> {
    let mut out = format!(
        "HTTP/1.1 {} {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nConnection: {}\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'self'; img-src 'self' data:; base-uri 'none'; frame-ancestors 'none'; form-action 'self'\r\n",
        reply.status,
        reason(reply.status),
        reply.content_type,
        reply.body.len(),
        if keep_alive { "keep-alive" } else { "close" }
    );
    if keep_alive {
        out.push_str(&format!(
            "Keep-Alive: timeout={}, max={}\r\n",
            idle_ms.div_ceil(1000),
            remaining
        ));
    }
    if reply.status == 405 {
        out.push_str("Allow: GET, POST\r\n");
    }
    if !reply.location.is_empty() {
        out.push_str(&format!("Location: {}\r\n", reply.location));
    }
    out.push_str("\r\n");
    if !head {
        out.push_str(&reply.body);
    }
    out.into_bytes()
}
struct Limits {
    idle_ms: u64,
    request_ms: u64,
    max_requests: usize,
    max_connections: usize,
}
fn setting(name: &str, default: u64, min: u64, max: u64) -> Result<u64> {
    let value = std::env::var(name)
        .ok()
        .map(|s| s.parse::<u64>())
        .transpose()
        .map_err(|_| "Invalid setting")?
        .unwrap_or(default);
    if value < min || value > max {
        return Err("Invalid setting".into());
    }
    Ok(value)
}
struct Connection {
    stream: TcpStream,
    input: Vec<u8>,
    output: Vec<u8>,
    sent: usize,
    requests: usize,
    closing: bool,
    dead: bool,
    activity: Instant,
    started: Option<Instant>,
}
impl Connection {
    fn new(stream: TcpStream, now: Instant) -> Self {
        Self {
            stream,
            input: Vec::new(),
            output: Vec::new(),
            sent: 0,
            requests: 0,
            closing: false,
            dead: false,
            activity: now,
            started: None,
        }
    }
    fn prepare(&mut self, now: Instant, limits: &Limits) {
        if self.dead || !self.output.is_empty() || self.input.is_empty() {
            return;
        }
        match parse(&self.input) {
            Ok(None) => (),
            Ok(Some(parsed)) => {
                self.requests += 1;
                let keep_alive = parsed.keep_alive && self.requests < limits.max_requests;
                let head = parsed.request.method == "HEAD";
                let reply = crate::app::handle(&parsed.request);
                self.output = serialize(
                    reply,
                    keep_alive,
                    limits.max_requests - self.requests,
                    limits.idle_ms,
                    head,
                );
                self.input = self.input[parsed.consumed..].to_vec();
                self.started = if self.input.is_empty() {
                    None
                } else {
                    Some(now)
                };
                self.sent = 0;
                self.closing = !keep_alive;
            }
            Err(e) => {
                let status = if e == "Request body too large" {
                    413
                } else {
                    400
                };
                self.output = serialize(
                    Reply::text(status, "The HTTP request could not be read."),
                    false,
                    0,
                    limits.idle_ms,
                    false,
                );
                self.sent = 0;
                self.closing = true;
                self.input.clear();
            }
        }
    }
    fn read(&mut self, now: Instant, limits: &Limits) {
        let mut buf = [0u8; 4096];
        match self.stream.read(&mut buf) {
            Ok(0) if self.input.is_empty() => self.dead = true,
            Ok(0) => {
                self.output = serialize(
                    Reply::text(400, "The HTTP request was incomplete."),
                    false,
                    0,
                    limits.idle_ms,
                    false,
                );
                self.closing = true;
            }
            Ok(count) => {
                if self.input.is_empty() && self.started.is_none() {
                    self.started = Some(now);
                }
                self.activity = now;
                self.input.extend_from_slice(&buf[..count]);
                if self.input.len() > 8192 + 32768 + 4096 {
                    self.dead = true;
                } else {
                    self.prepare(now, limits);
                }
            }
            Err(e)
                if e.kind() == io::ErrorKind::WouldBlock
                    || e.kind() == io::ErrorKind::Interrupted =>
            {
                ()
            }
            Err(_) => self.dead = true,
        }
    }
    fn write(&mut self, now: Instant, limits: &Limits) {
        match self.stream.write(&self.output[self.sent..]) {
            Ok(count) => {
                self.sent += count;
                self.activity = now;
                if self.sent == self.output.len() {
                    self.output.clear();
                    self.sent = 0;
                    if self.closing {
                        self.dead = true;
                    } else {
                        self.prepare(now, limits);
                    }
                }
            }
            Err(e)
                if e.kind() == io::ErrorKind::WouldBlock
                    || e.kind() == io::ErrorKind::Interrupted =>
            {
                ()
            }
            Err(_) => self.dead = true,
        }
    }
}
pub fn serve(port: u16) -> Result<()> {
    let limits = Limits {
        idle_ms: setting("CHAT_IDLE_TIMEOUT_MS", 5000, 100, 60000)?,
        request_ms: setting("CHAT_REQUEST_TIMEOUT_MS", 10000, 100, 120000)?,
        max_requests: setting("CHAT_MAX_REQUESTS", 100, 1, 10000)? as usize,
        max_connections: setting("CHAT_MAX_CONNECTIONS", 128, 2, 4096)? as usize,
    };
    let listener = TcpListener::bind(("127.0.0.1", port)).map_err(|e| e.to_string())?;
    listener.set_nonblocking(true).map_err(|e| e.to_string())?;
    println!("Rust chat comparison: http://127.0.0.1:{port}");
    let mut connections: Vec<Connection> = Vec::new();
    loop {
        let mut slots = vec![PollSlot {
            fd: listener.as_raw_fd(),
            events: READ,
            revents: 0,
        }];
        slots.extend(connections.iter().map(|c| PollSlot {
            fd: c.stream.as_raw_fd(),
            events: if c.output.is_empty() { READ } else { WRITE },
            revents: 0,
        }));
        // SAFETY: repr(C) slots are contiguous, writable, and alive for poll.
        if unsafe { poll(slots.as_mut_ptr(), slots.len(), 50) } < 0
            && io::Error::last_os_error().kind() != io::ErrorKind::Interrupted
        {
            return Err("Socket readiness poll failed".into());
        }
        let now = Instant::now();
        for (i, c) in connections.iter_mut().enumerate() {
            let ready = slots[i + 1].revents;
            if ready & FAILED != 0 {
                c.dead = true;
            } else if ready & WRITE != 0 && !c.output.is_empty() {
                c.write(now, &limits);
            } else if ready & (READ | HANGUP) != 0 && c.output.is_empty() {
                c.read(now, &limits);
            }
            if now.duration_since(c.activity) >= Duration::from_millis(limits.idle_ms)
                || c.started.is_some_and(|s| {
                    now.duration_since(s) >= Duration::from_millis(limits.request_ms)
                })
            {
                c.dead = true;
            }
        }
        connections.retain(|c| !c.dead);
        if slots[0].revents & READ != 0 {
            for _ in 0..32 {
                match listener.accept() {
                    Ok((stream, _)) => {
                        stream.set_nonblocking(true).map_err(|e| e.to_string())?;
                        if connections.len() < limits.max_connections {
                            connections.push(Connection::new(stream, now));
                        }
                    }
                    Err(e)
                        if e.kind() == io::ErrorKind::WouldBlock
                            || e.kind() == io::ErrorKind::Interrupted =>
                    {
                        break;
                    }
                    Err(e) => return Err(e.to_string()),
                }
            }
        }
    }
}
