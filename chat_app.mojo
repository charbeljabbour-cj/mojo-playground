"""Second application on the shared Mojo web core. No helpdesk imports."""

from std.os import getenv, makedirs
from std.sys import stderr
from web_core import (
    Request,
    Reply,
    HttpHandler,
    reply,
    failure,
    redirect,
    local_form_guard,
)
from web_forms import parse_fields, field, required, json_string
from local_storage import LocalFile
from chat_model import ChatStore
from chat_demo import demo_reply
from chat_views import chat_page


def directory() -> String:
    return getenv("CHAT_DATA_DIR", "data/chat")


def initialize() raises:
    var path = directory()
    makedirs(path, mode=0o700, exist_ok=True)
    with open(path + "/conversations.db", "a") as file:
        pass


def json_error(status: Int, message: String) -> Reply:
    return reply(
        '{"error":' + json_string(message) + "}", status, "application/json"
    )


def dispatch(request: Request) raises -> Reply:
    var rejection = local_form_guard(request)
    if rejection:
        return rejection.take()
    var target = request.target.split("?", 1)
    var path = String(target[0])
    if request.method == "GET":
        if path == "/health":
            return reply('{"status":"ok"}', content_type="application/json")
        if path == "/chat.css" or path == "/chat.js":
            with open(
                "examples/chat/"
                + ("chat.css" if path == "/chat.css" else "chat.js"),
                "r",
            ) as file:
                return reply(
                    file.read(),
                    content_type="text/css; charset=utf-8" if path
                    == "/chat.css" else "text/javascript; charset=utf-8",
                )
        if path == "/favicon.svg":
            return reply(
                (
                    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32'
                    ' 32"><rect width="32" height="32" rx="9"'
                    ' fill="#202622"/><text x="8" y="24" fill="white"'
                    ' font-family="sans-serif" font-size="24"'
                    ' font-weight="bold">m</text></svg>'
                ),
                content_type="image/svg+xml",
            )
    var root = directory()
    with LocalFile(root + "/conversations.lock", "a") as lock:
        lock.lock()
        var store = ChatStore()
        store.load(root + "/conversations.db")
        if request.method == "GET":
            if path == "/":
                return reply(chat_page(store))
            if path == "/api/conversations":
                return reply(
                    store.history_json(), content_type="application/json"
                )
            var segments = path.split("/")
            if (len(segments) == 3 and segments[1] == "c") or (
                len(segments) == 4
                and segments[1] == "api"
                and segments[2] == "conversations"
            ):
                var id: Int
                try:
                    id = Int(String(segments[len(segments) - 1]))
                except:
                    return json_error(400, "Invalid conversation number.")
                var i = store.index(id)
                if i < 0:
                    return json_error(404, "Conversation not found.")
                if segments[1] == "c":
                    return reply(chat_page(store, id))
                return reply(
                    store.conversations[i].json(),
                    content_type="application/json",
                )
        if request.method == "POST":
            if path == "/api/messages" or path == "/messages":
                var id: Int
                try:
                    var fields = parse_fields(request.body)
                    var text = required(fields, "message", 8000)
                    var id_text = field(fields, "id")
                    id = Int(id_text) if id_text != "" else 0
                    if id < 0:
                        raise Error("Invalid conversation number")
                    if id != 0 and store.index(id) < 0:
                        return json_error(404, "Conversation not found.")
                    id = store.send(id, text, demo_reply(text))
                except error:
                    return json_error(400, String(error))
                store.save(root + "/conversations.db")
                if path == "/messages":
                    return redirect("/c/" + String(id))
                return reply(
                    store.conversations[store.index(id)].json(),
                    content_type="application/json",
                )
            var segments = path.split("/")
            if (
                len(segments) == 5
                and segments[1] == "api"
                and segments[2] == "conversations"
            ):
                var id: Int
                try:
                    id = Int(String(segments[3]))
                except:
                    return json_error(400, "Invalid conversation number.")
                if store.index(id) < 0:
                    return json_error(404, "Conversation not found.")
                try:
                    if segments[4] == "rename":
                        store.rename(
                            id,
                            required(parse_fields(request.body), "title", 160),
                        )
                    elif segments[4] == "delete":
                        store.delete(id)
                    else:
                        return json_error(404, "Action not found.")
                except error:
                    return json_error(400, String(error))
                store.save(root + "/conversations.db")
                return reply(
                    store.history_json(), content_type="application/json"
                )
        return json_error(404, "Page not found.")


@fieldwise_init
struct ChatHandler(Copyable, HttpHandler):
    def handle(self, request: Request) -> Reply:
        try:
            return dispatch(request)
        except error:
            print("Chat request failed:", error, file=stderr)
            return json_error(
                500,
                (
                    "The conversation could not be saved or loaded. Try again;"
                    " check the server log if this continues."
                ),
            )
