# ![RealWorld Example App](logo.png)

> Lua codebase containing real world examples (CRUD, auth, advanced patterns, etc) that adheres to the [RealWorld](https://github.com/realworld-apps/realworld) spec and API.

### [Demo](https://demo.realworld.build/)&nbsp;&nbsp;&nbsp;&nbsp;[RealWorld](https://github.com/realworld-apps/realworld)

[中文版](README-CN.md) | English

Backend API built with **[lunet](https://github.com/lua-lunet/lunet)** (libuv + LuaJIT coroutine runtime) and **PostgreSQL**: CRUD, JWT auth, routing via the upstream `lunet.http_router`. Passes the RealWorld API compatibility suite (`specs/run-api-tests-hurl.sh`).

## How it works

```mermaid
sequenceDiagram
    participant Client
    participant Server as server.lua (lunet.socket)
    participant Lua as app/*.lua
    participant PostgreSQL

    Client->>Server: HTTP request (TCP)
    Server->>Lua: router.handle(ctx) — one lunet coroutine per connection, request JSON decoded by lunet.jsonic (Rust)
    Lua->>PostgreSQL: lunet.postgres (libuv thread pool, coroutine-safe)
    PostgreSQL-->>Lua: rows
    Lua-->>Server: response JSON encoded by dkjson (vendored with lunet.jsonic)
    Server-->>Client: HTTP response
```

- **lunet**: standalone libuv + LuaJIT runtime; `server.lua` runs its own accept loop with `lunet.socket`, one coroutine per connection
- **lunet.postgres**: PostgreSQL driver on libpq; queries run on libuv's thread pool so a slow query never blocks the event loop
- **lunet.security**: libsodium primitives through the release's own crypto cdylib — Argon2id password hashing ([app/password.lua](app/password.lua)), CSPRNG, and HS256 JWT encode/verify over URL-safe no-padding base64 from the linked library
- **lunet.jsonic**: request JSON decoded by the Rust jsonic parser; response JSON encoded by the bundled dkjson (see [Attribution](#attribution))
- **lunet.lnt_shared**: sharded in-process dictionary with atomic counters — backs the request metrics on `/health` ([app/metrics.lua](app/metrics.lua))
- **lunet.http_router**: routing table with `:param` extraction — safe under concurrent coroutines
- **lunet.http**: request/response (de)serialization over raw sockets; connections are persistent by default (HTTP/1.1 keep-alive), responses built with `persistent=false` declare close
- **lunet.http_context**: a small native Lua request/response table (`method`, `headers`, `status`, `write`); it replaces the earlier `ngx`-shaped compatibility layer rather than providing an OpenResty runtime.

## Resource footprint

Measured against two other RealWorld demo apps (Node.js and Python/Django):

| Metric | Lunet | Node.js | Python/Django |
|--------|-------|---------|---------------|
| Docker Image | 196 MB | ~450 MB | ~400 MB |
| Runtime Memory | 6.2 MB idle, 11.6 MB warm | ~50 MB | ~80 MB |
| Cold Start | 29 ms | ~500 ms | ~1 s |

Lunet provides the async I/O capabilities of Node.js with the resource
efficiency of native code.

Measurement context for the Lunet column: macOS arm64, colima
(Virtualization.Framework), lunet v0.21.6, PostgreSQL 16 (Docker Compose).
Docker image: `make docker-build` variant for `linux/arm64`. Runtime
memory: `VmRSS` of the server process inside the container, idle and after
a `hey -z 5s -c 16 /api/articles` burst (5,089 requests, all 200; stable
after idle settle). Cold start: launch → `/health` 200, host-native
(through `docker run` the same check is 121 ms, which is container
orchestration overhead, not application boot).

## Ten-minute vertical slice

After completing [Getting started](#getting-started), read and run the two Hurl files as one
small journey: [`specs/hurl/auth.hurl`](specs/hurl/auth.hurl) registers a user and
logs in; [`specs/hurl/articles.hurl`](specs/hurl/articles.hurl) creates and lists
that user's article.

1. **Minutes 0–2 — register.** Hurl sends `POST /api/users`. `server.lua` reads one
   request, the upstream router (`lunet.http_router`) selects the auth handler, the handler decodes and
   validates JSON, `app/db.lua` issues parameterized SQL, and the router encodes the
   response that Hurl asserts.
2. **Minutes 2–4 — log in.** `POST /api/users/login` follows the same path, adding
   password verification and JWT creation; Hurl captures the token for the next
   request.
3. **Minutes 4–7 — create an article.** `POST /api/articles` authenticates the
   token, validates title/description/body/tags, then uses an explicit database
   transaction to create the article and its tags before serializing the article.
4. **Minutes 7–10 — list it.** `GET /api/articles` routes to the list handler,
   fetches rows from PostgreSQL, formats each article into the API shape, and lets
   Hurl check the resulting list. Follow those calls in the named files before
   moving on to another endpoint.

## Deliberate limitations and tradeoffs

- The HTTP parser supports a small HTTP/1.1 subset from the upstream
  `lunet.http`: origin-form requests, CRLF headers, one value per header
  field, optional decimal `Content-Length`, and `Transfer-Encoding:
  chunked` (decoded). Connections are persistent by default (HTTP/1.1
  keep-alive); responses built with `persistent=false` declare
  `Connection: close`, HTTP/1.0 requests get one, and the query string is
  split off before routing.
- `server.lua` rides the upstream connection wrapper
  (`http.new_connection` / `next_request`), serving buffered requests on
  one connection sequentially. Sockets rely on the runtime's TCP_NODELAY
  default (Nagle off) — no per-socket tuning is needed; `socket.set_nodelay`
  exists only for deployments that must re-enable Nagle.
- PostgreSQL connections have a hard cap (default 40, `PGPOOL_MAX`) across idle,
  checked-out, and opening connections — below the server's `max_connections`,
  which the cap must never exceed. At the cap, a request coroutine waits
  cooperatively for a release; that is bounded pool pressure, not a fast
  overload response.
- Transactions are explicit callback blocks that keep work on one checked-out
  connection and commit or roll back as a unit. Ordinary queries borrow and release
  a connection individually, so multi-step writes must opt in to a transaction.
- Article presentation intentionally makes extra queries per article for tags and,
  when authenticated, favourite/follow state. This exposes the shaping work but is
  an N+1 query pattern and will not scale well with large result pages.
- PostgreSQL is chosen to keep relational SQL, constraints, and transactions in
  view. It also means a local PostgreSQL service and credentials are required; this
  is not an embedded-database example.
- There is no load shedding. Under sustained overload the server and waiting
  database coroutines queue work rather than deliberately returning `503`.

## Project structure

```
├── Makefile               # init, start, stop, test, lint, clean
├── server.lua              # Entry point: lunet accept loop, dispatches to router
├── index.html               # Landing page
├── app/
│   ├── routes.lua          # Route registration
│   ├── auth_routes.lua     # /api/users, /api/user
│   ├── article_routes.lua  # /api/articles, comments, favorites, tags
│   ├── profile_routes.lua  # /api/profiles
│   ├── web.lua             # Shared helpers (auth token resolution, responses)
│   ├── db.lua              # SQL queries via lunet.postgres
│   ├── password.lua        # Argon2id hashing via lunet.security
│   ├── metrics.lua         # Request counters via lunet.lnt_shared, exposed on /health
│   ├── config.lua          # Environment variable resolution
│   ├── response.lua        # Router response shapes
│   └── dotenv.lua          # .env file loader
├── nginx.conf                # nginx front: statics, gzip, /api proxy (optional; make frontend)
├── frontend/                 # Fetched frontend docroot (gitignored; make frontend)
├── scripts/
│   ├── lunet_fetch_release_v0.21.6.lua # Fetches the lunet release into .lunet/
│   ├── frontend.sh           # Fetches the prebuilt frontend into frontend/
│   ├── bundle.sh             # Repacks Unix release + app into a self-extracting .run
│   └── bundle.sh              # Repacks the Unix release + app into a self-extracting .run
├── windows/                   # Windows packaging, stack scripts, and Hurl runner
├── .lunet/                  # lunet binaries and types (gitignored; created by make deps)
├── dist/                    # Self-extracting app bundles (gitignored; make bundle)
├── sql/schema.sql          # PostgreSQL schema
├── specs/                  # RealWorld Hurl compatibility suite + OpenAPI spec
└── target/                 # Runtime files: pid, logs, local Postgres data dir (gitignored)
```

Runtime state (pid, logs) lives under `target/`; `make clean` empties it (and refuses while the server is up).

## Getting started

The disposable Compose path requires Docker and the PostgreSQL client (`psql`); [mise](https://mise.jdx.dev/) provides hurl and lua-language-server.

```bash
cp .env.example .env   # PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD, JWT_SECRET

make dev       # start disposable PostgreSQL, load sql/schema.sql, start the API
make seed      # create demo@example.com / demo-password and a demo article
make test      # run the RealWorld API compatibility suite (Hurl)
make load-test # read-dominated load test with hey, concurrency doubling 1 -> 64
make lint      # lua-language-server static analysis
make stop      # stop the server
make clean     # remove runtime files in target/
make bundle    # repack release + app into a self-extracting dist/*.run
```

On Windows, run the full local compatibility check with Docker Desktop providing
PostgreSQL:

```powershell
pwsh -File windows/test-hurl.ps1 -StartPostgres
```

The script checks for Hurl 8.x, installs it with `mise` or the official `winget`
package when it is missing, starts the v0.21.6 Windows runtime, waits for `/health`,
and runs every Hurl compatibility file against the endpoint.

`make db-down` removes the Compose container and its database volume. To use an existing PostgreSQL instance instead, skip `make db-up`, set its connection values in `.env`, then run `make init` and `make start`.

## API documentation

The local OpenAPI server is `http://localhost:8081/api`. Run `make api-docs` and open <http://localhost:8082/> to browse `specs/openapi.yml` in Swagger UI; run `make api-docs-stop` when finished.

## Binary dependencies (`.lunet/`)

`make deps` runs `scripts/lunet_fetch_release_v0.21.6.lua` to download and install the
tagged `v0.21.6` release from [lunet releases](https://github.com/lua-lunet/lunet/releases)
into `.lunet/v0.21.6/`. The fetcher verifies archive SHA-256 against release metadata,
installs atomically into a staging directory, and is idempotent:

- `lunet-run` + `lunet.so`
- drivers `lunet/{postgres,mysql,httpc,sqlite3core}.so`
- Lua modules `lunet/{lnt_shared,jsonic,paxe,postgres_tx,mysql_tx,sqlite3,security,sodium,http,http_context,http_router,http_caps}.lua` + the crypto/jsonic/paxe/lnt_shared cdylibs
- `types/` LuaCATS annotations (`.luarc.json` references this directory to power `make lint`) and Teal `.d.tl` definitions

`lunet-run` prepends its own directory to `package.path` and `package.cpath`, so all
lunet modules resolve without app-side configuration. A host Lua interpreter (5.1+,
LuaJIT, or via `mise`) is required only to run the fetcher script.

Runtime shared libraries:

- **macOS**: `brew install luajit libuv libpq libsodium zlib`
- **Debian/Ubuntu**: `apt install libluajit-5.1-2 libuv1 libpq5 libsodium23 libsqlite3-0`
  plus an unversioned `libsodium.so` symlink for FFI (created in the [Dockerfile](Dockerfile)).
- **Windows**: download `realworld-conduit-windows-amd64.zip` from the release, extract it,
  and run `pwsh -File windows/start-stack.ps1`. The ZIP carries the v0.21.6 runtime,
  the full `frontend/` Conduit UI, and its required DLLs, including libuv, zlib, SQLite,
  libsodium/crypto, PostgreSQL, MySQL, OpenSSL, and the MSVC runtime; see
  [windows/README.md](windows/README.md) for the complete setup.

## Docker

```bash
make docker-build
docker run --rm -p 8081:8081 --env-file .env realworld-lua
```

The image targets `linux/amd64` (upstream also publishes `linux-arm64` and `windows-amd64`).

## Optional extra: the frontend behind nginx (not part of the demo)

`make frontend` fetches a prebuilt frontend into `frontend/` and serves it
through nginx ([nginx.conf](nginx.conf)) — gzip, cache headers, SPA fallbacks,
and `/api/*` reverse-proxied to the backend on `:8081`:

```bash
make frontend       # fetch the frontend (first run), serve on :8083
make frontend-stop
```

Requires nginx on `PATH` (`brew install nginx` on macOS). Open
<http://localhost:8083/>. The page calls the API same-origin via the proxy.
Port overrides, in case either default collides with something on the
machine: `make frontend FRONTEND_PORT=18443 BACKEND_PORT=8084`.

- [scripts/frontend.sh](scripts/frontend.sh) fetches the pinned frontend (see
  [Attribution](#attribution)) and patches: API base → `/api`; dead theme-CDN link →
  vendored classic Conduit CSS.
- `nginx.conf` serves the static frontend and proxies `/api/` to the backend.
  Edge settings are stated explicitly, following the doctrine in lunet v0.21.6's
  `ext/http/README.md` and `docs/SECURITY_ARCHITECTURE.md`: parser caps pinned to
  match lunet's (`large_client_header_buffers 4 8k` = 32 KiB header section,
  `client_max_body_size 1m` = 1 MiB body) so the edge always answers first and
  lunet is never the strictest link; drip timeouts (`client_header_timeout` /
  `client_body_timeout 10s`); `proxy_request_buffering on` stated on purpose; and
  real upstream keep-alive via an `upstream` pool (`keepalive 32`) with
  `proxy_http_version 1.1` and an empty hop-by-hop `Connection` header — stating
  defaults on purpose, since they change across nginx versions. nginx is named
  for illustration only (OpenResty, Envoy, Caddy, Traefik, HAProxy exist): always
  read the latest documentation of whichever edge you deploy.
  Demo-grade defaults on a high port; for production, adapt it into your
  site's configuration rather than running it as-is.
- Hurl suite through the frontend: `HOST=http://localhost:8083 bash specs/run-api-tests-hurl.sh`

## vanilla-pod-js frontend (measured)

[![frontend served](https://img.shields.io/badge/frontend%20gzipped-23.4%20kB-green)](vanilla-pod-js/README.md)
[![cold start](https://img.shields.io/badge/cold%20start-73%20ms-green)](vanilla-pod-js/README.md)
[![RSS](https://img.shields.io/badge/RSS-11%20MB-green)](vanilla-pod-js/README.md)

[vanilla-pod-js/](vanilla-pod-js/) is a second frontend option: the full Conduit
RealWorld UI in framework-free, bundler-free vanilla JavaScript — light-DOM web
components, JTD-validated frozen data at the API boundary, zero runtime
dependencies, and no build step. Install it with
`./scripts/frontend-vanilla-pod.sh`, then serve it with `make frontend`
(nginx, [nginx.conf](nginx.conf)).

Measured on macOS arm64, lunet v0.21.6, PostgreSQL 16, browser page-load asset
closure of the home route (16 files: HTML + theme CSS + all ES modules):

| Metric | Value |
|--------|-------|
| Frontend, home page asset closure, raw | 114 kB (114,170 bytes) |
| Frontend, home page asset closure, gzipped as served | 23.4 kB (23,949 bytes) |
| Build steps before first paint | 0 (no bundler, no transpiler) |
| lunet backend cold start (launch → `/health` 200) | 29 ms |
| lunet backend RSS at idle | 11.0 MB |
| lunet backend RSS after a 3,000-request burst (16 concurrent) | ~25 MB |
| Read throughput (5 s, concurrency 16, `hey`) | ~4,400 requests/s list, ~6,600 requests/s detail |

The browser parity of this frontend was verified against the real lunet
backend end to end: register, sign in, global feed, tag filter, article page,
comments, favourite toggle, follow toggle, profile (articles + favourites),
settings save, and the editor (create article).

## Attribution

The backend is licensed [MIT](LICENSE). Third-party material:

In `.lunet/v0.21.6/` (all part of the lunet release archive):

- **dkjson** (`.lunet/v0.21.6/lunet/dkjson-encode-v2.10.lua`) — JSON encode/decode for Lua by
  David Kolf, [MIT](http://dkolf.de/dkjson-lua). The encode half of `lunet.jsonic`.
- **jsonic** (`.lunet/v0.21.6/lunet/jsonic.lua` + `.lunet/v0.21.6/lunet/liblunet_jsonic.*`) — fast JSON parser
  ([jsonic](https://github.com/g1mv/jsonic), MIT/Apache-2.0) behind lunet's FFI binding;
  the decode half. License texts: [lunet `ext/jsonic/`](https://github.com/lua-lunet/lunet/tree/v0.21.6/ext/jsonic).

In `frontend/` (optional, not committed):

- **[daodao-bot/realworld-html-js-simple](https://github.com/daodao-bot/realworld-html-js-simple)** —
  vanilla HTML/JS RealWorld frontend, pinned commit `cac2d502`, [Unlicense](https://unlicense.org);
  its `LICENSE` is fetched alongside. Two fetch-time patches applied as above.
- **Conduit demo theme** (`main.css`) — code & design from the
  [RealWorld](https://github.com/realworld-apps/realworld) demo (MIT); bundles Bootstrap v4
  (MIT, © Twitter, Inc.). Original CDN defunct; vendored from a
  [Wayback Machine snapshot](https://web.archive.org/web/20250708043359/https://demo.productionready.io/main.css).
- **Icons/fonts** load from CDNs in the browser: [Ionicons](https://ionicons.com) (MIT),
  Google Fonts (SIL OFL 1.1).

RealWorld name and API spec: [RealWorld](https://github.com/realworld-apps/realworld) (MIT).

## Load testing

`make load-test` runs [specs/run-load-tests.sh](specs/run-load-tests.sh) (requires
[hey](https://github.com/rakyll/hey)): read-heavy mix (~99% reads) at concurrency
doubling 1 → 64; fails on any HTTP 500. `server.lua` has no load shedding — under
sustained overload it queues rather than returning 503.

## Versioning

Tags follow the lunet runtime — we keep no independent chronology of our own.

- **Bump release** (tag `v0.21.6`; one per lunet version, always the bare
  version number): pins the new lunet runtime. Notes state what is new in
  lunet and what that changed in the demo app — the API surfaces adopted
  and the local code deleted.
- **Improvement releases** (tag `v0.21.6-<short-sha>`): demo-app or docs
  changes between bumps, no new lunet. The sha is the commit carrying the
  change. Notes are the full diff against the bump tag — everything that
  has changed since the upgrade, however many interim releases passed.
- **Rule for consumers: use the latest release.** When a new improvement
  release supersedes an older one, the older interim tag and release are
  deleted; only the bump tag and the latest `-sha` release survive.

So `v0.21.6` is the baseline and `v0.21.6-7f8df8c` reads as "the v0.21.6
upgrade plus the change in commit `7f8df8c`".

## License

[MIT](LICENSE) — third-party components under their own licenses, see [Attribution](#attribution).
