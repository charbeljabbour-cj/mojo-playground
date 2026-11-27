//! Native closed-loop HTTP load client shared by both server implementations.
use std::{
    env,
    io::{BufRead, BufReader, Read, Write},
    net::TcpStream,
    sync::{Arc, Barrier},
    thread,
    time::{Duration, Instant},
};
struct Client {
    stream: BufReader<TcpStream>,
    request: Vec<u8>,
}
impl Client {
    fn new(port: u16, method: &str, path: &str, body: &str, keep_alive: bool) -> Self {
        let stream = TcpStream::connect(("127.0.0.1", port)).unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(10)))
            .unwrap();
        stream
            .set_write_timeout(Some(Duration::from_secs(10)))
            .unwrap();
        let request = format!("{method} {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: {}\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: {}\r\n\r\n{body}", if keep_alive { "keep-alive" } else { "close" }, body.len()).into_bytes();
        Self {
            stream: BufReader::new(stream),
            request,
        }
    }
    fn send(&mut self) -> bool {
        self.stream.get_mut().write_all(&self.request).unwrap();
        let mut line = String::new();
        self.stream.read_line(&mut line).unwrap();
        assert!(
            line.starts_with("HTTP/1.1 200 "),
            "Unexpected response: {line}"
        );
        let mut length = None;
        let mut close = false;
        loop {
            line.clear();
            assert!(
                self.stream.read_line(&mut line).unwrap() > 0,
                "Truncated header"
            );
            if line == "\r\n" {
                break;
            }
            let (name, value) = line.trim_end().split_once(':').unwrap();
            if name.eq_ignore_ascii_case("content-length") {
                length = Some(value.trim().parse::<usize>().unwrap());
            }
            if name.eq_ignore_ascii_case("connection") && value.trim().eq_ignore_ascii_case("close")
            {
                close = true;
            }
        }
        let mut remaining = length.expect("Missing Content-Length");
        let mut buf = [0u8; 16384];
        while remaining > 0 {
            let count = remaining.min(buf.len());
            self.stream.read_exact(&mut buf[..count]).unwrap();
            remaining -= count;
        }
        close
    }
}
fn main() {
    // port path concurrency seconds mode [POST body count]; count > 0 overrides duration.
    let a: Vec<String> = env::args().collect();
    assert!(a.len() >= 6);
    let port: u16 = a[1].parse().unwrap();
    let path = a[2].clone();
    let concurrency: usize = a[3].parse().unwrap();
    let seconds: f64 = a[4].parse().unwrap();
    let keep_alive = a[5] == "keepalive";
    let method = a.get(6).cloned().unwrap_or_else(|| "GET".into());
    let body = a.get(7).cloned().unwrap_or_default();
    let count: usize = a.get(8).map(|s| s.parse().unwrap()).unwrap_or(0);
    let barrier = Arc::new(Barrier::new(concurrency + 1));
    let mut handles = Vec::new();
    for worker in 0..concurrency {
        let (path, method, body, barrier) =
            (path.clone(), method.clone(), body.clone(), barrier.clone());
        handles.push(thread::spawn(move || {
            let mut client = Some(Client::new(port, &method, &path, &body, keep_alive));
            let mut samples = Vec::new();
            barrier.wait();
            let start = Instant::now();
            let mut completed = 0;
            let target = if count > 0 {
                count / concurrency + usize::from(worker < count % concurrency)
            } else {
                usize::MAX
            };
            while completed < target && (count > 0 || start.elapsed().as_secs_f64() < seconds) {
                let started = Instant::now();
                if client.is_none() {
                    client = Some(Client::new(port, &method, &path, &body, keep_alive));
                }
                let close = client.as_mut().unwrap().send();
                if close || !keep_alive {
                    client = None;
                }
                samples.push(started.elapsed().as_secs_f64() * 1000.0);
                completed += 1;
            }
            (samples, start.elapsed().as_secs_f64())
        }));
    }
    barrier.wait();
    let mut samples = Vec::new();
    let mut elapsed = 0f64;
    for handle in handles {
        let (mut values, seconds) = handle.join().unwrap();
        samples.append(&mut values);
        elapsed = elapsed.max(seconds);
    }
    samples.sort_by(f64::total_cmp);
    let n = samples.len();
    let percentile = |p: f64| {
        samples[((n as f64 * p).ceil() as usize)
            .saturating_sub(1)
            .min(n - 1)]
    };
    println!(
        "{{\"requests\":{n},\"seconds\":{elapsed},\"requests_per_second\":{},\"p50_ms\":{},\"p95_ms\":{},\"p99_ms\":{}}}",
        n as f64 / elapsed,
        percentile(0.5),
        percentile(0.95),
        percentile(0.99)
    );
}
