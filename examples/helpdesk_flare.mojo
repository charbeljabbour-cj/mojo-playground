"""Flare transport for the shared helpdesk; one worker for comparison."""

from flare.http import HttpServer, Router, Request, Response
from flare.net import SocketAddr
from helpdesk_app import handle, port_for
from helpdesk_model import initialize


def route(req: Request) raises -> Response:
    var result = handle(
        req.method,
        req.url,
        req.text(),
        req.headers.get("Content-Type"),
        req.headers.get("Host"),
        req.headers.get("Origin"),
        "flare",
    )
    var response = Response(
        result.status, body=List[UInt8](result.body.as_bytes())
    )
    response.headers.set("Content-Type", result.content_type)
    response.headers.set("Cache-Control", "no-store")
    response.headers.set("X-Content-Type-Options", "nosniff")
    response.headers.set(
        "Content-Security-Policy",
        (
            "default-src 'self'; img-src 'self' data:; base-uri 'none';"
            " frame-ancestors 'none'; form-action 'self'"
        ),
    )
    if result.location != "":
        response.headers.set("Location", result.location)
    return response^


def main() raises:
    initialize("flare")
    var port = port_for(8081)
    var router = Router()
    router.get("/", route)
    router.get("/health", route)
    router.get("/style.css", route)
    router.get("/api/tickets", route)
    router.get("/tickets/new", route)
    router.get("/tickets/:id", route)
    router.post("/tickets", route)
    router.post("/tickets/:id", route)
    router.post("/tickets/:id/comments", route)
    router.fallback(route)
    var server = HttpServer.bind(SocketAddr.localhost(port))
    print("Flare helpdesk: http://127.0.0.1:", port, sep="", flush=True)
    server.serve(router^, num_workers=1)
