//! Equivalent chat domain/storage operations; no crates beyond Rust's stdlib.
use std::{
    collections::BTreeMap,
    fs::{self, File, OpenOptions},
    io::{Read, Write},
    os::fd::AsRawFd,
    path::Path,
};
pub type Result<T> = std::result::Result<T, String>;
const MAX_STORAGE: usize = 16 * 1024 * 1024;
unsafe extern "C" {
    fn flock(fd: i32, operation: i32) -> i32;
}

pub fn encode(text: &str) -> String {
    let mut out = String::new();
    for b in text.bytes() {
        if b.is_ascii_alphanumeric() || b"-._~".contains(&b) {
            out.push(b as char);
        } else {
            out.push('%');
            out.push(b"0123456789ABCDEF"[(b / 16) as usize] as char);
            out.push(b"0123456789ABCDEF"[(b % 16) as usize] as char);
        }
    }
    out
}
pub fn decode(text: &str) -> Result<String> {
    let bytes = text.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' {
            if i + 2 >= bytes.len() {
                return Err("Incomplete percent encoding".into());
            }
            let h = |b: u8| {
                (b as char)
                    .to_digit(16)
                    .ok_or("Invalid percent encoding".to_string())
            };
            out.push((h(bytes[i + 1])? * 16 + h(bytes[i + 2])?) as u8);
            i += 3;
        } else {
            out.push(if bytes[i] == b'+' { b' ' } else { bytes[i] });
            i += 1;
        }
    }
    if out.contains(&0) {
        return Err("NUL bytes are not allowed".into());
    }
    String::from_utf8(out).map_err(|_| "Invalid UTF-8".into())
}
pub fn fields(text: &str) -> Result<BTreeMap<String, String>> {
    let mut result = BTreeMap::new();
    for item in text.split('&') {
        let (key, value) = item.split_once('=').unwrap_or((item, ""));
        let key = decode(key)?;
        if key.is_empty() {
            continue;
        }
        if result.insert(key, decode(value)?).is_some() {
            return Err("Duplicate form field".into());
        }
    }
    Ok(result)
}
pub fn field<'a>(f: &'a BTreeMap<String, String>, key: &str) -> &'a str {
    f.get(key).map(String::as_str).unwrap_or("")
}
pub fn required(f: &BTreeMap<String, String>, key: &str, max: usize) -> Result<String> {
    let text = field(f, key).trim();
    if text.is_empty() || text.len() > max {
        return Err(format!("Missing or oversized field: {key}"));
    }
    Ok(text.into())
}
pub fn number(text: &str) -> Result<i64> {
    text.parse().map_err(|_| "Invalid number".into())
}
pub fn html(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&#39;")
}
pub fn json(text: &str) -> String {
    let mut text = text.replace('\\', "\\\\").replace('"', "\\\"");
    for i in 1u8..32 {
        text = text.replace(i as char, &format!("\\u00{i:02x}"));
    }
    format!("\"{text}\"")
}
#[derive(Clone)]
pub struct Message {
    pub role: String,
    pub content: String,
}
#[derive(Clone)]
pub struct Conversation {
    pub id: i64,
    pub title: String,
    pub updated: i64,
    pub messages: Vec<Message>,
}
impl Conversation {
    pub fn summary(&self) -> String {
        format!(
            "{{\"id\":{},\"title\":{},\"updated\":{},\"message_count\":{}}}",
            self.id,
            json(&self.title),
            self.updated,
            self.messages.len()
        )
    }
    pub fn json(&self) -> String {
        let messages: Vec<_> = self
            .messages
            .iter()
            .map(|m| {
                format!(
                    "{{\"role\":{},\"content\":{}}}",
                    json(&m.role),
                    json(&m.content)
                )
            })
            .collect();
        format!(
            "{{\"id\":{},\"title\":{},\"responder\":\"demo\",\"messages\":[{}]}}",
            self.id,
            json(&self.title),
            messages.join(",")
        )
    }
}
pub struct Store {
    pub conversations: Vec<Conversation>,
    pub next_id: i64,
    pub next_order: i64,
}
impl Store {
    pub fn new() -> Self {
        Self {
            conversations: Vec::new(),
            next_id: 1,
            next_order: 1,
        }
    }
    pub fn index(&self, id: i64) -> Option<usize> {
        self.conversations.iter().position(|c| c.id == id)
    }
    pub fn order(&self) -> Vec<usize> {
        let mut out = Vec::new();
        for _ in 0..self.conversations.len() {
            let mut selected: Option<usize> = None;
            for i in 0..self.conversations.len() {
                if out.contains(&i) {
                    continue;
                }
                if selected
                    .is_none_or(|j| self.conversations[i].updated > self.conversations[j].updated)
                {
                    selected = Some(i);
                }
            }
            out.push(selected.unwrap());
        }
        out
    }
    pub fn history_json(&self) -> String {
        format!(
            "[{}]",
            self.order()
                .iter()
                .map(|&i| self.conversations[i].summary())
                .collect::<Vec<_>>()
                .join(",")
        )
    }
    pub fn send(&mut self, id: i64, text: &str, answer: String) -> Result<i64> {
        let text = text.trim();
        if text.is_empty() || text.len() > 8000 {
            return Err("Enter a message up to 8000 bytes.".into());
        }
        if answer.is_empty() || answer.len() > 12000 {
            return Err("Invalid demo response".into());
        }
        let i = match self.index(id) {
            Some(i) => {
                if self.conversations[i].messages.len() >= 200 {
                    return Err("This conversation is full. Start a new chat.".into());
                }
                i
            }
            None if id != 0 => return Err("Conversation not found".into()),
            None => {
                if self.conversations.len() >= 100 {
                    return Err("The workspace is full. Delete a conversation first.".into());
                }
                let clean = text.replace(['\n', '\r'], " ");
                let mut title: String = clean.chars().take(42).collect();
                if text.chars().count() > 42 {
                    title.push('…');
                }
                self.conversations.push(Conversation {
                    id: self.next_id,
                    title,
                    updated: self.next_order,
                    messages: Vec::new(),
                });
                self.next_id += 1;
                self.conversations.len() - 1
            }
        };
        self.conversations[i].messages.push(Message {
            role: "user".into(),
            content: text.into(),
        });
        self.conversations[i].messages.push(Message {
            role: "assistant".into(),
            content: answer,
        });
        self.conversations[i].updated = self.next_order;
        self.next_order += 1;
        Ok(self.conversations[i].id)
    }
    pub fn rename(&mut self, id: i64, title: &str) -> Result<()> {
        let i = self.index(id).ok_or("Conversation not found")?;
        let title = title.trim();
        if title.is_empty() || title.len() > 160 {
            return Err("Enter a title up to 160 bytes.".into());
        }
        self.conversations[i].title = title.into();
        self.conversations[i].updated = self.next_order;
        self.next_order += 1;
        Ok(())
    }
    pub fn delete(&mut self, id: i64) -> Result<()> {
        let i = self.index(id).ok_or("Conversation not found")?;
        self.conversations.remove(i);
        Ok(())
    }
    pub fn load(path: &Path) -> Result<Self> {
        let mut contents = String::new();
        File::open(path)
            .map_err(|e| e.to_string())?
            .take(MAX_STORAGE as u64 + 1)
            .read_to_string(&mut contents)
            .map_err(|e| e.to_string())?;
        if contents.len() > MAX_STORAGE {
            return Err("Chat storage exceeds the workspace limit".into());
        }
        let mut store = Self::new();
        let mut has_meta = false;
        for line in contents.lines().filter(|s| !s.is_empty()) {
            let f = fields(line)?;
            match field(&f, "kind") {
                "meta" => {
                    if has_meta {
                        return Err("Duplicate chat metadata".into());
                    }
                    store.next_id = number(&required(&f, "next_id", 20)?)?;
                    store.next_order = number(&required(&f, "next_order", 20)?)?;
                    has_meta = true;
                }
                "conversation" => {
                    let id = number(&required(&f, "id", 20)?)?;
                    if id <= 0 || store.index(id).is_some() {
                        return Err("Invalid stored conversation".into());
                    }
                    store.conversations.push(Conversation {
                        id,
                        title: required(&f, "title", 160)?,
                        updated: number(&required(&f, "updated", 20)?)?,
                        messages: Vec::new(),
                    });
                }
                "message" => {
                    let i = store
                        .index(number(&required(&f, "id", 20)?)?)
                        .ok_or("Orphaned message")?;
                    let role = required(&f, "role", 20)?;
                    if role != "user" && role != "assistant" {
                        return Err("Invalid selection".into());
                    }
                    store.conversations[i].messages.push(Message {
                        role,
                        content: required(&f, "content", 12000)?,
                    });
                }
                _ => return Err("Unknown chat storage record".into()),
            }
        }
        if !contents.is_empty() && !has_meta {
            return Err("Missing chat metadata".into());
        }
        if store.next_id < 1
            || store.next_order < 1
            || store
                .conversations
                .iter()
                .any(|c| c.id >= store.next_id || c.updated >= store.next_order)
        {
            return Err("Invalid chat sequence".into());
        }
        Ok(store)
    }
    pub fn save(&self, path: &Path) -> Result<()> {
        let mut data = format!(
            "kind=meta&next_id={}&next_order={}\n",
            self.next_id, self.next_order
        );
        for c in &self.conversations {
            data.push_str(&format!(
                "kind=conversation&id={}&title={}&updated={}\n",
                c.id,
                encode(&c.title),
                c.updated
            ));
            for m in &c.messages {
                data.push_str(&format!(
                    "kind=message&id={}&role={}&content={}\n",
                    c.id,
                    m.role,
                    encode(&m.content)
                ));
            }
        }
        if data.len() > MAX_STORAGE {
            return Err("The workspace storage is full".into());
        }
        let temporary = path.with_extension("db.tmp");
        let mut file = File::create(&temporary).map_err(|e| e.to_string())?;
        file.write_all(data.as_bytes()).map_err(|e| e.to_string())?;
        drop(file);
        File::open(&temporary)
            .and_then(|f| f.sync_all())
            .map_err(|e| e.to_string())?;
        fs::rename(temporary, path).map_err(|e| e.to_string())
    }
}
pub fn lock(path: &Path) -> Result<File> {
    let file = OpenOptions::new()
        .create(true)
        .append(true)
        .open(path)
        .map_err(|e| e.to_string())?;
    // SAFETY: file owns a live descriptor for the entire read/modify/write scope.
    if unsafe { flock(file.as_raw_fd(), 2) } != 0 {
        return Err("Cannot lock local storage".into());
    }
    Ok(file)
}
