use crate::{
    demo,
    http::{Reply, Request},
    model::{self, Result, Store},
    views,
};
use std::{
    fs::{self, OpenOptions},
    path::PathBuf,
};
pub fn directory() -> PathBuf {
    std::env::var_os("CHAT_DATA_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| "data/rust-chat".into())
}
pub fn initialize() -> Result<()> {
    use std::os::unix::fs::DirBuilderExt;
    let dir = directory();
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&dir)
        .map_err(|e| e.to_string())?;
    OpenOptions::new()
        .append(true)
        .create(true)
        .open(dir.join("conversations.db"))
        .map_err(|e| e.to_string())?;
    Ok(())
}
fn json_error(status: u16, message: &str) -> Reply {
    Reply::json(status, format!("{{\"error\":{}}}", model::json(message)))
}
fn dispatch(r: &Request) -> Result<Reply> {
    let host = r.header("host");
    let hostname = host.split(':').next().unwrap_or("");
    if hostname != "127.0.0.1" && hostname != "localhost" {
        return Ok(Reply::text(403, "Use the local workspace address."));
    }
    if r.method != "GET" && r.method != "POST" {
        return Ok(Reply::text(405, "This action accepts GET or POST."));
    }
    if r.body.len() > 32768 {
        return Ok(Reply::text(413, "The request is too large."));
    }
    if r.method == "POST" {
        let origin = r.header("origin");
        if !origin.is_empty() && origin != format!("http://{host}") {
            return Ok(Reply::text(403, "Submit the form from this workspace."));
        }
        if r.header("content-type")
            .split(';')
            .next()
            .unwrap_or("")
            .trim()
            != "application/x-www-form-urlencoded"
        {
            return Ok(Reply::text(415, "Submit this action using a form."));
        }
    }
    let path = r.target.split('?').next().unwrap_or("");
    if r.method == "GET" {
        if path == "/health" {
            return Ok(Reply::json(200, "{\"status\":\"ok\"}".into()));
        }
        if path == "/chat.css" || path == "/chat.js" {
            return Ok(Reply {
                status: 200,
                body: fs::read_to_string(format!("examples/chat{path}"))
                    .map_err(|e| e.to_string())?,
                content_type: if path == "/chat.css" {
                    "text/css; charset=utf-8"
                } else {
                    "text/javascript; charset=utf-8"
                },
                location: String::new(),
            });
        }
        if path == "/favicon.svg" {
            return Ok(Reply { status: 200, body: "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 32 32\"><rect width=\"32\" height=\"32\" rx=\"9\" fill=\"#202622\"/><text x=\"8\" y=\"24\" fill=\"white\" font-family=\"sans-serif\" font-size=\"24\" font-weight=\"bold\">m</text></svg>".into(), content_type: "image/svg+xml", location: String::new() });
        }
    }
    let root = directory();
    let _guard = model::lock(&root.join("conversations.lock"))?;
    let file = root.join("conversations.db");
    let mut store = Store::load(&file)?;
    let parts: Vec<_> = path.split('/').collect();
    if r.method == "GET" {
        if path == "/" {
            return Ok(Reply::html(views::page(&store, 0)?));
        }
        if path == "/api/conversations" {
            return Ok(Reply::json(200, store.history_json()));
        }
        if (parts.len() == 3 && parts[1] == "c")
            || (parts.len() == 4 && parts[1] == "api" && parts[2] == "conversations")
        {
            let id = match model::number(parts.last().unwrap()) {
                Ok(id) => id,
                Err(_) => return Ok(json_error(400, "Invalid conversation number.")),
            };
            let Some(i) = store.index(id) else {
                return Ok(json_error(404, "Conversation not found."));
            };
            if parts[1] == "c" {
                return Ok(Reply::html(views::page(&store, id)?));
            }
            return Ok(Reply::json(200, store.conversations[i].json()));
        }
    }
    if r.method == "POST" {
        if path == "/api/messages" || path == "/messages" {
            let parsed = (|| -> Result<i64> {
                let f = model::fields(&r.body)?;
                let text = model::required(&f, "message", 8000)?;
                let id_text = model::field(&f, "id");
                let id = if id_text.is_empty() {
                    0
                } else {
                    model::number(id_text)?
                };
                if id < 0 {
                    return Err("Invalid conversation number".into());
                }
                if id != 0 && store.index(id).is_none() {
                    return Err("NOT_FOUND".into());
                }
                store.send(id, &text, demo::reply(&text))
            })();
            let id = match parsed {
                Ok(id) => id,
                Err(e) if e == "NOT_FOUND" => {
                    return Ok(json_error(404, "Conversation not found."));
                }
                Err(e) => return Ok(json_error(400, &e)),
            };
            store.save(&file)?;
            if path == "/messages" {
                return Ok(Reply {
                    status: 303,
                    body: String::new(),
                    content_type: "text/plain; charset=utf-8",
                    location: format!("/c/{id}"),
                });
            }
            return Ok(Reply::json(
                200,
                store.conversations[store.index(id).unwrap()].json(),
            ));
        }
        if parts.len() == 5 && parts[1] == "api" && parts[2] == "conversations" {
            let id = match model::number(parts[3]) {
                Ok(id) => id,
                Err(_) => return Ok(json_error(400, "Invalid conversation number.")),
            };
            if store.index(id).is_none() {
                return Ok(json_error(404, "Conversation not found."));
            }
            let result = match parts[4] {
                "rename" => model::fields(&r.body)
                    .and_then(|f| model::required(&f, "title", 160))
                    .and_then(|title| store.rename(id, &title)),
                "delete" => store.delete(id),
                _ => return Ok(json_error(404, "Action not found.")),
            };
            if let Err(e) = result {
                return Ok(json_error(400, &e));
            }
            store.save(&file)?;
            return Ok(Reply::json(200, store.history_json()));
        }
    }
    Ok(json_error(404, "Page not found."))
}
pub fn handle(r: &Request) -> Reply {
    match dispatch(r) {
        Ok(reply) => reply,
        Err(e) => {
            eprintln!("Chat request failed: {e}");
            json_error(
                500,
                "The conversation could not be saved or loaded. Try again; check the server log if this continues.",
            )
        }
    }
}
