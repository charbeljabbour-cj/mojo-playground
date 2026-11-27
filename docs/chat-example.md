# Second app: Mojo Chat

Mojo Chat is a ChatGPT-style interface built as a second application on the
custom Mojo server. The user selected **local demo replies**. No AI model is
connected, no API key is needed, and replies are labeled deterministic demos.

## Run

```bash
make chat
# http://localhost:8083
```

The native app runs on loopback. Configure `CHAT_PORT` and `CHAT_DATA_DIR` to use
another port/workspace. Default conversation storage is ignored `data/chat/`.
The server uses the same bounded nonblocking HTTP implementation as the helpdesk;
its timeout/request/connection settings have the `CHAT_` prefix.

## Interface

- New conversations and recent-history sidebar.
- Conversation title search, rename, and delete.
- Saved message threads, including follow-up messages and process-restart persistence.
- Starter prompts with preset demo replies and a generic clearly labeled demo responder.
- Enter to send; Shift+Enter for a line break; Ctrl/Cmd+K for a new chat.
- Copy replies and download a conversation as Markdown.
- Persistent light/dark appearance and a mobile sidebar.
- Server-rendered initial pages and a native HTML form fallback; JavaScript enhances
  navigation, actions, and message submission.

Copy uses the browser clipboard API, normally available on localhost. If the
browser denies clipboard access, the UI tells the user to select/copy the text.
Conversation search is over titles. Export is a local file download, not a public
share link. The app has no attachments, voice mode, or model inference.

## What the second app proves

The first server implementation imported helpdesk routing and response objects
directly. Building the chat app exposed that coupling; it has now been removed.

Shared implementation used by both applications:

- `web_core.mojo`: `Request`, `Reply`, `HttpHandler`, status/response helpers,
  configurable port parsing, and a reusable local form-request guard.
- `web_forms.mojo`: UTF-8 URL/form handling, validation helpers, HTML escaping,
  and JSON string escaping extracted from the original helpdesk model.
- `native_http.mojo`: application-neutral HTTP parser/serializer, keep-alive,
  buffers, limits, deadlines, and event loop. It is generic over `HttpHandler`.
- `native_socket.mojo`: Linux nonblocking socket readiness and I/O.
- `local_storage.mojo`: file locking and sync primitives.
- The existing uv build helper now uses application specs to build/run different
  entry points and binaries; chat does not fetch Flare or Dodo.

Application-specific code:

- `chat_model.mojo`: conversations, messages, ordering, and local storage format.
- `chat_app.mojo`: chat routes and storage transactions.
- `chat_demo.mojo`: deterministic, visibly labeled reply behavior.
- `chat_views.mojo` and `examples/chat/`: page rendering and UI assets.
- `examples/chat.mojo`: entry point supplying `ChatHandler` to `serve_http`.

The helpdesk supplies `HelpdeskHandler` to that same server. Chat has no helpdesk
module imports. Domain rules and each app's visual design remain separate. Route
selection is still implemented inside each application handler; this is not yet
a full reusable route-registration or middleware system.

## Verification

```bash
make check
make build
make chat-test
```

Mojo model tests check conversation state, UTF-8 titles, validation, and ID
allocation. The chat HTTP suite has 36 checks covering pages/assets, demo
labeling, escaping, forms/API messages, follow-ups, rename/delete, invalid
requests, concurrent requests, unique IDs, restart persistence, failed writes,
keep-alive, idle clients, and app/core import separation. The existing helpdesk
contract and custom transport tests remain in the default checks. Optional
Flare/Dodo contracts are verified separately.

Static desktop/mobile layouts were visually inspected and JavaScript syntax
was checked. This is not a full browser interaction/accessibility evaluation.
The app is a local single-workspace prototype without authentication, database
storage, or real model integration. It demonstrates reuse and does not establish
production readiness.

## Local storage limits

The workspace allows 100 conversations, 200 messages per conversation, an
8,000-byte user message, and a 16 MiB encoded storage file. Sequential IDs are
persisted independently of existing records, so deleted IDs are not reused.
A locked read/modify/write transaction publishes the new file atomically after
syncing it. File storage is for this prototype; database/recovery work in the
production foundation plan remains outstanding.
