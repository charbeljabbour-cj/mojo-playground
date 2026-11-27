"""Transport-independent routing shared by custom, Flare, and Dodo servers."""

from local_storage import LocalFile
from std.collections import Dict
from std.os import getenv
from std.sys import stderr
from helpdesk_model import Store, parse_fields, field, data_directory
from helpdesk_views import (
    dashboard,
    new_ticket,
    ticket_detail,
    error_page,
    matches,
)


from web_core import (
    MAX_BODY,
    Reply,
    Request,
    HttpHandler,
    reply,
    port_for,
    reason,
)


def failure(status: Int, message: String) -> Reply:
    return reply(error_page(status, message), status)


def redirect(id: Int) -> Reply:
    return Reply(303, "", "text/plain; charset=utf-8", "/tickets/" + String(id))


def dispatch(
    method: String,
    target: String,
    body: String,
    content_type: String,
    host: String,
    origin: String,
    adapter: String,
) raises -> Reply:
    # This experiment is loopback-only and deliberately has no user accounts.
    var hostname = host.split(":")[0]
    if hostname != "127.0.0.1" and hostname != "localhost":
        return failure(403, "Use the local workspace address.")
    if method != "GET" and method != "POST":
        return failure(405, "This action accepts GET or POST.")
    if body.byte_length() > MAX_BODY:
        return failure(413, "The submitted request is too large.")
    if method == "POST":
        if origin != "" and origin != "http://" + host:
            return failure(403, "Submit the form from this workspace.")
        if (
            String(content_type.split(";")[0]).strip()
            != "application/x-www-form-urlencoded"
        ):
            return failure(415, "Submit this action using a form.")
    var parts = target.split("?", 1)
    var path = String(parts[0])
    if method == "GET" and path == "/health":
        return reply('{"status":"ok"}', content_type="application/json")
    if method == "GET" and path == "/style.css":
        with open("examples/helpdesk.css", "r") as file:
            return reply(file.read(), content_type="text/css; charset=utf-8")
    if method == "GET" and path == "/tickets/new":
        return reply(new_ticket())
    var directory = data_directory(adapter)
    # Advisory lock covers the entire read-modify-publish transaction. It also
    # lets a future multi-worker experiment use the same data without lost writes.
    with LocalFile(directory + "/tickets.lock", "a") as lock:
        lock.lock()
        var store = Store()
        store.load(directory + "/tickets.db")
        if method == "GET" and (path == "/" or path == "/api/tickets"):
            var query: Dict[String, String]
            try:
                query = parse_fields(
                    String(parts[1]) if len(parts) == 2 else String()
                )
            except:
                return failure(400, "Check the search fields.")
            var search = field(query, "q")
            var status = field(query, "status")
            if path == "/":
                return reply(dashboard(store, search, status))
            var result = String("[")
            var separator = String()
            for ticket in store.tickets:
                if matches(ticket, search, status):
                    result += separator + ticket.json()
                    separator = ","
            return reply(result + "]", content_type="application/json")
        if method == "POST" and path == "/tickets":
            var id: Int
            try:
                id = store.create(parse_fields(body))
            except:
                return failure(400, "Check the form fields and try again.")
            store.save(directory + "/tickets.db")
            return redirect(id)
        if path.startswith("/tickets/"):
            var segments = path.split("/")
            if len(segments) < 3 or len(segments) > 4:
                return failure(404, "Ticket not found.")
            var id: Int
            try:
                id = Int(String(segments[2]))
            except:
                return failure(400, "Invalid ticket number.")
            var index = store.index(id)
            if index < 0:
                return failure(404, "Ticket not found.")
            if len(segments) == 3:
                if method == "GET":
                    return reply(ticket_detail(store.tickets[index]))
                try:
                    store.update(index, parse_fields(body))
                except:
                    return failure(400, "Check the ticket details.")
                store.save(directory + "/tickets.db")
                return redirect(id)
            if segments[3] == "comments" and method == "POST":
                try:
                    store.comment(index, parse_fields(body))
                except:
                    return failure(400, "Enter a name and reply.")
                store.save(directory + "/tickets.db")
                return redirect(id)
        return failure(404, "Page not found.")


def handle(
    method: String,
    target: String,
    body: String,
    content_type: String,
    host: String,
    origin: String,
    adapter: String,
) -> Reply:
    try:
        return dispatch(
            method, target, body, content_type, host, origin, adapter
        )
    except error:
        print("Helpdesk request failed:", error, file=stderr)
        return failure(
            500, "The request failed. Check the server log before retrying."
        )


@fieldwise_init
struct HelpdeskHandler(Copyable, HttpHandler):
    def handle(self, request: Request) -> Reply:
        return handle(
            request.method,
            request.target,
            request.body,
            request.content_type,
            request.host,
            request.origin,
            "custom",
        )
