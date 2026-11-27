"""Mojo-rendered chat pages with progressive browser interactions."""

from chat_model import ChatStore, Conversation
from std.collections import Dict
from web_forms import html_escape, render_template


def icon(name: String) -> String:
    var path: String
    if name == "edit":
        path = (
            '<path d="M12 5H5a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h12a2 2 0 0 0'
            ' 2-2v-7M16 3l5 5M10 14l3-1 8-8a2.1 2.1 0 0 0-3-3l-8 8-1 4Z"/>'
        )
    elif name == "menu":
        path = (
            '<rect x="3" y="4" width="18" height="16" rx="3"/><path d="M9'
            ' 4v16"/>'
        )
    elif name == "search":
        path = '<circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 4 4"/>'
    elif name == "send":
        path = '<path d="M12 19V5m-6 6 6-6 6 6"/>'
    elif name == "more":
        path = (
            '<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12"'
            ' r="1"/><circle cx="19" cy="12" r="1"/>'
        )
    elif name == "export":
        path = '<path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"/>'
    elif name == "moon":
        path = (
            '<path d="M20.5 13A8.5 8.5 0 0 1 11 3.5 8.5 8.5 0 1 0 20.5 13Z"/>'
        )
    elif name == "copy":
        path = (
            '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M15'
            ' 8V4H4v11h4"/>'
        )
    elif name == "chevron":
        path = '<path d="m8 10 4 4 4-4"/>'
    elif name == "close":
        path = '<path d="m6 6 12 12M6 18 18 6"/>'
    elif name == "spark":
        path = (
            '<path d="m12 3 2.5 6.5L21 12l-6.5 2.5L12 21l-2.5-6.5L3'
            ' 12l6.5-2.5L12 3Z"/>'
        )
    elif name == "book":
        path = (
            '<path d="M12 5v15M3 4h5a4 4 0 0 1 4 2 4 4 0 0 1 4-2h5v15h-5a4 4 0'
            ' 0 0-4 2 4 4 0 0 0-4-2H3V4Z"/>'
        )
    elif name == "bulb":
        path = (
            '<path d="M9 18h6m-5 3h4M8 14a6 6 0 1 1 8 0c-1 1-1 2-1'
            ' 2H9s0-1-1-2Z"/>'
        )
    else:
        path = (
            '<rect x="4" y="4" width="16" height="16" rx="4"/><path d="M8'
            ' 12h8m-8 4h5m-5-8h6"/>'
        )
    return (
        '<svg viewBox="0 0 24 24" width="20" height="20" fill="none"'
        ' stroke="currentColor" stroke-width="1.65" stroke-linecap="round"'
        ' stroke-linejoin="round" aria-hidden="true">'
        + path
        + "</svg>"
    )


def history(store: ChatStore, active: Int) -> String:
    var result = String()
    for i in store.order():
        var conversation = store.conversations[i].copy()
        result += (
            '<div class="history-item'
            + (" selected" if conversation.id == active else "")
            + '" data-id="'
            + String(conversation.id)
            + '"><a href="/c/'
            + String(conversation.id)
            + '" title="'
            + html_escape(conversation.title)
            + '">'
            + html_escape(conversation.title)
            + '</a><button class="icon-button history-more" data-menu="'
            + String(conversation.id)
            + '" aria-label="Actions for '
            + html_escape(conversation.title)
            + '">'
            + icon("more")
            + "</button></div>"
        )
    if result == "":
        result = (
            '<p class="empty-history">Your conversations will appear here.</p>'
        )
    return result


def transcript(conversation: Conversation) -> String:
    var result = '<div class="transcript" id="transcript">'
    for message in conversation.messages:
        if message.role == "user":
            result += (
                '<article class="message user-message"><div class="user-bubble'
                ' message-text">'
                + html_escape(message.content)
                + "</div></article>"
            )
        else:
            result += (
                '<article class="message assistant-message"><div'
                ' class="assistant-heading"><span'
                ' class="mini-mark">m</span><strong>Mojo</strong><span'
                ' class="reply-label">Local demo</span></div><div'
                ' class="message-text">'
                + html_escape(message.content)
                + '</div><div class="message-actions"><button'
                ' class="icon-button copy-message" aria-label="Copy reply">'
                + icon("copy")
                + "</button></div></article>"
            )
    return result + "</div>"


def welcome() raises -> String:
    with open("examples/chat/welcome.html", "r") as file:
        return file.read()


def chat_page(store: ChatStore, active: Int = 0) raises -> String:
    var i = store.index(active)
    var title = store.conversations[i].title if i >= 0 else String(
        "New conversation"
    )
    var landing = welcome()
    var content = transcript(store.conversations[i]) if i >= 0 else landing
    var template = String()
    with open("examples/chat/page.html", "r") as file:
        template = file.read()
    var values = Dict[String, String]()
    values["ACTIVE"] = String(active)
    values["INPUT_ID"] = String(active) if active > 0 else ""
    values["EXPORT_DISABLED"] = "" if i >= 0 else " disabled"
    values["WELCOME"] = landing
    values["HISTORY"] = history(store, active)
    values["CONTENT"] = content
    values["TITLE"] = html_escape(title)
    return render_template(template, values)
