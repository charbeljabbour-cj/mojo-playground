"""Dodo App transport for the shared helpdesk; one worker for comparison."""

from dodo.http import Request, Response
from dodo.http.app import App, PathParams, serve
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
        "dodo",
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


@fieldwise_init
struct TicketPath(PathParams):
    var id: Int


def route_ticket(req: Request, path: TicketPath) raises -> Response:
    return route(req)


def main() raises:
    initialize("dodo")
    var port = port_for(8082)
    var app = App()
    app.get["/"](route)
    app.get["/health"](route)
    app.get["/style.css"](route)
    app.get["/api/tickets"](route)
    app.get["/tickets/new"](route)
    app.get["/tickets/{id}"](route_ticket)
    app.post["/tickets"](route)
    app.post["/tickets/{id}"](route_ticket)
    app.post["/tickets/{id}/comments"](route_ticket)
    print("Dodo helpdesk: http://127.0.0.1:", port, sep="", flush=True)
    serve(app^, port=port, num_workers=1)
