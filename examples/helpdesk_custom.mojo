"""Custom nonblocking HTTP transport written in Mojo over Linux sockets."""

from helpdesk_model import initialize
from helpdesk_app import port_for, HelpdeskHandler
from native_http import serve_http, configured_limits


def main() raises:
    initialize("custom")
    serve_http(
        port_for(8080),
        HelpdeskHandler(),
        configured_limits(),
        "Custom Mojo helpdesk",
    )
