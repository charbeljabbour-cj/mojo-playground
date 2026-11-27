"""A persistent chat interface on the same HTTP core as the helpdesk."""

from chat_app import ChatHandler, initialize
from web_core import port_for
from native_http import serve_http, configured_limits


def main() raises:
    initialize()
    serve_http(
        port_for(8083, "CHAT_PORT"),
        ChatHandler(),
        configured_limits("CHAT"),
        "Mojo Chat",
    )
