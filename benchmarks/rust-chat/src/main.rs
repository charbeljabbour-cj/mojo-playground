//! Optional Rust comparison implementation; the primary application remains Mojo.
mod app;
mod demo;
mod http;
mod model;
mod views;
fn main() -> Result<(), String> {
    app::initialize()?;
    let port: u16 = std::env::var("CHAT_PORT")
        .unwrap_or_else(|_| "8084".into())
        .parse()
        .map_err(|_| "Invalid port")?;
    if port == 0 {
        return Err("Invalid port".into());
    }
    http::serve(port)
}
