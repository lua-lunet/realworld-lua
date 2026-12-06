# Windows Conduit stack

The Windows release ZIP is self-contained: it includes the Lunet v0.21.6
runtime and DLLs, the PostgreSQL-backed API, the complete framework-free
Conduit UI under `frontend/`, the Hurl specifications, and these PowerShell
helpers.

## Prerequisites

Install PowerShell 7, Docker Desktop, and nginx. With WinGet:

```powershell
winget install --id freenginx.nginx --exact
```

Hurl 8.x is installed on demand by `test-hurl.ps1`. It first checks `PATH`,
then tries the pinned `mise` toolchain, and finally the official WinGet package:

```powershell
winget install --id Orange-OpenSource.Hurl --exact
```

PostgreSQL can be supplied by Docker Desktop, or an existing PostgreSQL 16+
server can be configured with `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, and
`PGPASSWORD`.

## Scripts

- `start.ps1` starts only the API on loopback (default `127.0.0.1:8081`).
- `start-stack.ps1` starts the API and nginx, serves `frontend/` on
  `127.0.0.1:8083`, and proxies `/api/` to the API.
- `stop-stack.ps1` stops nginx and the packaged API process.
- `test-hurl.ps1` checks or installs Hurl, optionally starts PostgreSQL with
  `-StartPostgres`, starts the API, and runs every file under `specs/hurl/`.
- `bundle.ps1` creates the self-contained Windows ZIP from a checkout.

## Full local verification

From the extracted release directory:

```powershell
Copy-Item .env.example .env -ErrorAction SilentlyContinue
docker compose -p realworld-lua-release --env-file .env.example up -d --wait postgres
Get-Content .\sql\schema.sql | docker compose -p realworld-lua-release --env-file .env.example exec -T postgres psql -U postgres -d realworld
pwsh -File .\windows\start-stack.ps1
```

Open `http://127.0.0.1:8083/` and use the Conduit UI to register, create an
article with tags, verify it in the global feed and tag filter, and delete it.
Then run the API compatibility suite through the packaged endpoint:

```powershell
pwsh -File .\windows\test-hurl.ps1 -NoStart -BaseUrl http://127.0.0.1:8081
pwsh -File .\windows\stop-stack.ps1
docker compose -p realworld-lua-release down
```

The scripts bind only to loopback by default. Do not expose the development
ports directly when putting the stack on a network.
