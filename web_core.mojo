"""Application-neutral HTTP contract for the custom Mojo app server."""

from std.collections import Optional
from std.os import getenv

comptime MAX_BODY = 32768


@fieldwise_init
struct Request(Movable):
    var method: String
    var target: String
    var body: String
    var content_type: String
    var host: String
    var origin: String


@fieldwise_init
struct Reply(Movable):
    var status: Int
    var body: String
    var content_type: String
    var location: String


trait HttpHandler:
    def handle(self, request: Request) -> Reply:
        ...


def reply(
    body: String,
    status: Int = 200,
    content_type: String = "text/html; charset=utf-8",
) -> Reply:
    return Reply(status, body, content_type, "")


def failure(status: Int, message: String) -> Reply:
    return reply(message, status, "text/plain; charset=utf-8")


def redirect(location: String) -> Reply:
    return Reply(303, "", "text/plain; charset=utf-8", location)


def port_for(default: Int, variable: String = "HELPDESK_PORT") raises -> UInt16:
    var port = Int(getenv(variable, String(default)))
    if port < 1 or port > 65535:
        raise Error(variable, " must be between 1 and 65535")
    return UInt16(port)


def reason(status: Int) -> String:
    if status == 200:
        return "OK"
    if status == 201:
        return "Created"
    if status == 303:
        return "See Other"
    if status == 400:
        return "Bad Request"
    if status == 403:
        return "Forbidden"
    if status == 404:
        return "Not Found"
    if status == 405:
        return "Method Not Allowed"
    if status == 409:
        return "Conflict"
    if status == 413:
        return "Content Too Large"
    if status == 415:
        return "Unsupported Media Type"
    return "Internal Server Error"


def local_form_guard(request: Request) raises -> Optional[Reply]:
    var host = request.host.split(":")[0]
    if host != "127.0.0.1" and host != "localhost":
        return failure(403, "Use the local workspace address.")
    if request.method != "GET" and request.method != "POST":
        return failure(405, "This action accepts GET or POST.")
    if request.body.byte_length() > MAX_BODY:
        return failure(413, "The request is too large.")
    if request.method == "POST":
        if request.origin != "" and request.origin != "http://" + request.host:
            return failure(403, "Submit the form from this workspace.")
        if (
            String(request.content_type.split(";")[0]).strip()
            != "application/x-www-form-urlencoded"
        ):
            return failure(415, "Submit this action using a form.")
    return None
