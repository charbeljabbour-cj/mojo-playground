use crate::model::{self, Conversation, Result, Store};
use std::{collections::BTreeMap, fs};
fn icon(name: &str) -> String {
    let path = match name {
        "more" => {
            r#"<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>"#
        }
        "copy" => r#"<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M15 8V4H4v11h4"/>"#,
        _ => unreachable!(),
    };
    format!(
        r#"<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">{path}</svg>"#
    )
}
fn history(store: &Store, active: i64) -> String {
    let mut out = String::new();
    for i in store.order() {
        // Match the current Mojo view's explicit per-conversation copy.
        let c = store.conversations[i].clone();
        let title = model::html(&c.title);
        out.push_str(&format!(r#"<div class="history-item{}" data-id="{}"><a href="/c/{}" title="{}">{}</a><button class="icon-button history-more" data-menu="{}" aria-label="Actions for {}">{}</button></div>"#, if c.id == active { " selected" } else { "" }, c.id, c.id, title, title, c.id, title, icon("more")));
    }
    if out.is_empty() {
        out = "<p class=\"empty-history\">Your conversations will appear here.</p>".into();
    }
    out
}
fn transcript(c: &Conversation) -> String {
    let mut out = "<div class=\"transcript\" id=\"transcript\">".to_string();
    for m in &c.messages {
        if m.role == "user" {
            out.push_str(&format!("<article class=\"message user-message\"><div class=\"user-bubble message-text\">{}</div></article>", model::html(&m.content)));
        } else {
            out.push_str(&format!("<article class=\"message assistant-message\"><div class=\"assistant-heading\"><span class=\"mini-mark\">m</span><strong>Mojo</strong><span class=\"reply-label\">Local demo</span></div><div class=\"message-text\">{}</div><div class=\"message-actions\"><button class=\"icon-button copy-message\" aria-label=\"Copy reply\">{}</button></div></article>", model::html(&m.content), icon("copy")));
        }
    }
    out + "</div>"
}
fn render(template: &str, values: &BTreeMap<&str, String>) -> Result<String> {
    let mut out = String::new();
    let mut rest = template;
    while let Some(start) = rest.find("{{") {
        out.push_str(&rest[..start]);
        let end = rest[start + 2..]
            .find("}}")
            .ok_or("Unclosed template marker")?
            + start
            + 2;
        out.push_str(
            values
                .get(&rest[start + 2..end])
                .ok_or("Unknown template marker")?,
        );
        rest = &rest[end + 2..];
    }
    out.push_str(rest);
    Ok(out)
}
pub fn page(store: &Store, active: i64) -> Result<String> {
    let c = store.index(active).map(|i| &store.conversations[i]);
    let title = c.map(|c| c.title.as_str()).unwrap_or("New conversation");
    let landing = fs::read_to_string("examples/chat/welcome.html").map_err(|e| e.to_string())?;
    let content = c.map(transcript).unwrap_or_else(|| landing.clone());
    let template = fs::read_to_string("examples/chat/page.html").map_err(|e| e.to_string())?;
    render(
        &template,
        &BTreeMap::from([
            ("ACTIVE", active.to_string()),
            (
                "INPUT_ID",
                if active > 0 {
                    active.to_string()
                } else {
                    String::new()
                },
            ),
            (
                "EXPORT_DISABLED",
                if c.is_some() { "" } else { " disabled" }.into(),
            ),
            ("WELCOME", landing),
            ("HISTORY", history(store, active)),
            ("CONTENT", content),
            ("TITLE", model::html(title)),
        ]),
    )
}
