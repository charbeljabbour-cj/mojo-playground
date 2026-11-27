# General-purpose Mojo application foundation

Decision: build a custom-owned general-purpose Mojo application foundation.

Status: architecture and delivery plan. The running helpdesk is a local prototype;
this document does not certify it or any dependency for production.

## Objective

Build a reusable foundation for web applications and APIs, with Mojo application
code, uv-managed development tooling, and optional modules for specialized work.
The helpdesk is the first reference app. The same foundation should be usable for
internal tools, public-facing applications, dashboards, portals, and services.
Each application's deployment, data sensitivity, traffic, and availability needs
still determine its production acceptance criteria. “General purpose” does not
make every workload safe or supported automatically.

User constraints:

- Keep development on the newest available Mojo nightly; fix compatibility issues.
- Use uv explicitly. Python helpers are allowed for development/testing, not the web backend.
- Implement server/application behavior, validation, persistence integration, and
  page rendering in Mojo. Use HTML/CSS and browser JavaScript as needed.
- Custom is the application foundation and default build/test/run path.
- Retain Flare and Dodo only as optional benchmark/reference implementations.
- Support different identity providers and app types, without binding every app
  to a company tenant or requiring every optional feature.

## Current evidence and limits

A second reference app now exists: [Mojo Chat](chat-example.md). It supplies a
separate handler/model/UI to the same custom HTTP core. This extracted the HTTP
contract and form/text helpers out of the helpdesk. Chat uses explicitly selected
local demo replies and does not add model inference or production identity/data
capabilities.

The latest recorded comparison has 33 shared helpdesk checks per adapter, two
transport probes per adapter, and 22 extra custom transport regressions. It
verifies a bounded local workflow, payload consistency, persistence after process
restart, and selected networking behavior. It is not an HTTP conformance suite,
a security audit, a database recovery test, or an availability demonstration.

- Custom now has keep-alive, nonblocking concurrent sockets, framing/buffer limits,
  and deadlines. We own its parser, Linux socket ABI layer, and maintenance.
- Flare has framework-level sessions, CSRF helpers, request limits, and operational
  primitives in its source. We have not integrated or verified these as a secure
  application stack. Its [security documentation](https://github.com/ehsanmok/flare/blob/main/docs/security.md)
  explicitly reports zero known production deployments at this assessment.
- Dodo has typed application routes and database driver/pool/migration code. Its
  [README](https://github.com/dodo-mojo/dodo) labels the project pre-alpha. Those
  database paths have not been exercised by this project's file-backed helpdesk.
- Lightbug is [archived](https://github.com/Lightbug-HQ/lightbug_http), targets Mojo
  0.26.2.x, and fails an import probe on our 1.3 nightly's removal of fn. A port is
  a separate framework-maintenance project, not a missing production-app module.

None of these facts establishes that our current stack is production-ready.

## Proposed application architecture

Start with one deployable application process and explicit module boundaries.
Separate application requirements from the transport adapter's request/response
objects. Keep existing experiments while choosing one tested deployment profile
for the first real app. Avoid maintaining three complete authentication/database
implementations simply to retain the transport comparison.

The custom Mojo HTTP event loop is the primary transport and the basis for the
application foundation. We own its parser, connection lifecycle, routing,
application interfaces, page rendering, validation, and subsequent identity/data
integration. Flare and Dodo remain optional benchmark references and sources of
engineering comparisons. Their availability must not be required to build or
verify our application. No Lightbug fork is planned.

Custom ownership does not itself establish production readiness. The same
release gates apply to code we write and dependencies we select. System libraries
such as libc, libpq, and reviewed cryptographic libraries can supply platform,
PostgreSQL, and cryptographic primitives through Mojo FFI. PostgreSQL, identity
providers, and TLS ingress remain standard infrastructure. These choices retain
Mojo application code and avoid coupling the app to another Mojo web framework.

| Module | Responsibility | Initial direction |
| --- | --- | --- |
| App/runtime | Configuration, lifecycle, typed errors, middleware order | Reusable Mojo module; validated startup config; fail clearly on missing required configuration |
| HTTP | Routes, limits, deadlines, proxy trust, shutdown, readiness | Own nonblocking Mojo event loop and framing; extend with conformance and failure tests |
| Pages and APIs | Escaped templates, forms, validation, JSON, pagination, API errors | Server-rendered HTML/CSS first, JS where needed; reusable components and API contract |
| Identity | Login, logout, sessions, OIDC callback/token validation | Pluggable OIDC provider; provider-specific settings outside core code |
| Authorization | Resource access, roles, owner/organization boundaries | Explicit application policies; deny by default; exercise every privileged operation |
| Database | Parameterized SQL, transactions, pooling, deadlines, migrations | Own Mojo repository/pool/migration layer; evaluate libpq FFI as the initial PostgreSQL connection primitive |
| Files | Upload size/type rules, safe names, access checks, object storage | Optional module; metadata in database; app-authorized downloads |
| Background work | Durable jobs, retries, idempotency, cancellation, email delivery | Optional worker process; persistent queue/outbox once the app needs it |
| Observability | Request IDs, structured logs, metrics, error reporting, audit events | Shared conventions, redaction rules, readiness distinct from liveness |
| Operations | Build/package, health checks, secrets, restart/drain, migrations, recovery | Linux container/native artifact; conventional TLS ingress; managed data services where useful |
| App tooling | New-app scaffold, local run/test/build/migrate, example config | uv-managed helpers and Make commands; separate development and runtime dependencies |

PostgreSQL, identity services, TLS ingress, and object storage are infrastructure.
The Mojo app can use them without implementing database servers, password/identity
systems, or cryptographic algorithms itself. HTTPS termination may live at a
standard ingress; trusted proxy headers and private backend reachability must be
configured and verified together.

An OIDC abstraction allows Entra ID, other enterprise providers, and customer
identity providers to be evaluated without tying all generated apps to one
provider. Public account registration, password recovery, and MFA belong to the
chosen identity service and app policies; they are not automatically supplied by
a Bearer token extractor or a signed-cookie utility.

Database access must use bounded offloading or nonblocking operations so a
network/database wait does not stall our HTTP event loop. The first database
experiment should evaluate libpq's nonblocking parameterized-query API through
Mojo FFI, including connection setup/TLS, timeouts, errors, and cancellation.
We will own the Mojo-facing API, transaction handling, pooling, and migrations.
The benchmark references do not become runtime dependencies of that layer.

## First end-to-end milestone

Deliver a reference application that can be reproduced on a clean machine:

1. Extract the helpdesk's application state and repository boundary so persistence
   is no longer coupled to a local file or a particular HTTP adapter.
2. Implement the custom Mojo PostgreSQL path over an evaluated connection primitive: parameter binding, pooled connections,
   transaction rollback, schema migrations, and database/readiness configuration.
   Keep the current file-store experiment available for the comparison.
3. Add provider-independent login/session interfaces with one working OIDC
   provider in a local test environment. Validate issuer, audience, signature/key
   rotation, state, nonce, PKCE, callback behavior, expiry, and logout/revocation.
   External browser callbacks and production provider registration remain explicit
   integration requirements; no device-code authentication fallback.
4. Protect ticket reads/writes with tested authorization: requesters access their
   own records, agents access authorized queues, admins manage app settings.
   Browser mutations require session and CSRF protections; API access has an
   explicit identity/authorization policy.
5. Extend our custom HTTP/application layers with bounded requests, correct proxy/host configuration, structured logs,
   graceful termination, a container/native build, and deterministic startup and
   migration commands.
6. Demonstrate that a second small app can use the foundation without copying
   helpdesk-specific rules. Add a scaffold only after that boundary works.

The milestone is complete when the protected CRUD workflow is exercised in a
staging-like environment, including database and identity failures, and can be
reproduced from a clean checkout. It is the first production candidate, not a
blanket production claim for every possible application.

## Release gates

Every gate needs recorded evidence for the chosen app, environment, compiler,
framework revisions, and build artifact. No gate below is claimed complete by
this design document.

| Gate | Required evidence |
| --- | --- |
| Reproducible artifact | Exact compiler/dependency revisions, compatibility patches, native library versions, clean-machine build, and artifact identity |
| Identity and authorization | OIDC negative tests, session expiry/revocation and cookie behavior, CSRF, role/owner checks, unauthorized direct/API requests |
| Data integrity | Parameter binding, concurrent updates, rollback, migration success/failure and locking, connection/pool exhaustion and recovery |
| Data recovery | Backup plus restore rehearsal, migration/deployment rollback or forward-recovery plan, declared recovery objectives |
| HTTP/application behavior | Relevant protocol conformance/differential tests, malformed input, partial I/O, slow clients, timeouts, bounded resource use, actual ingress settings |
| Browser behavior | Login/logout and protected CRUD through a browser, accessible forms/errors, responsive layouts, session and security-header behavior over HTTPS |
| Operations | Restart and graceful drain, meaningful readiness, failure visibility, log redaction, secrets injection, rollout and rollback rehearsal |
| Sustained workload | App-specific concurrency/latency/error targets; soak duration and memory/FD/connection/pool bounds; dependency outages and recovery |
| Maintenance | Supported platform/version policy, security/dependency monitoring, patch ownership, update/release procedure and incident response ownership |

Production readiness is scoped to a tested release and workload. Passing local
benchmarks or a short set of successful HTTP requests cannot replace these gates.
Formal/compliance or high-assurance requirements require additional specialist
review and evidence appropriate to that application.

## Nightly development and deployment

Keep make setup/update-nightly tracking the newest compiler as requested. Normal
commands continue to use uv run --locked during a development session. Commit
the tested lockfile and any compatibility fixes together.

Deployment uses an immutable artifact built from a recorded compiler and source
revision that passed the release gates. A new nightly starts a new validation
cycle; it does not replace a live process's compiler or dependencies silently.
Retain the prior deployable artifact for rollback and verify database migration
compatibility. Main development stays on nightly while deployed releases remain
reproducible.

## Optional capabilities after the reference app

Add modules when there is a real consumer and an acceptance test: WebSockets/SSE,
API tokens and webhooks, file uploads, durable notifications/jobs, multi-tenancy,
search/cache, and AI/GPU/model integrations. Some workloads benefit from separate
processes for crash isolation and scaling. They should not become mandatory
dependencies of a small CRUD app.

## Fork policy

Build the reusable app/HTTP layers in this repository. Keep third-party web
frameworks isolated as optional benchmark references, with explicit revisions and
compatibility patches. Preserve their historical measurements without presenting
them as the app's chosen production architecture. Creating or adopting a framework
fork is a separate decision, not a prerequisite for custom development.

The next implementation milestone is our own persistence boundary plus a tested
PostgreSQL connection/query path. Authentication, authorization, recovery, and the
remaining release gates follow in the protected reference app. The current
helpdesk remains a prototype until the applicable gates have evidence.
