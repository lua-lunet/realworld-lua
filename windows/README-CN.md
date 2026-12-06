# Windows Conduit 栈

Windows 发布 ZIP 是自包含的：包含 Lunet v0.21.6 运行时及 DLL、基于
PostgreSQL 的 API、`frontend/` 下完整的无框架 Conduit UI、Hurl 规范以及
这些 PowerShell 辅助脚本。

## 前置条件

安装 PowerShell 7、Docker Desktop 和 nginx。使用 WinGet：

```powershell
winget install --id freenginx.nginx --exact
```

`test-hurl.ps1` 会按需安装 Hurl 8.x：先检查 `PATH`，再尝试固定版本的
`mise` 工具链，最后使用官方 WinGet 软件包：

```powershell
winget install --id Orange-OpenSource.Hurl --exact
```

PostgreSQL 可以由 Docker Desktop 提供，也可以使用现有的 PostgreSQL 16+
服务器，并配置 `PGHOST`、`PGPORT`、`PGDATABASE`、`PGUSER` 和 `PGPASSWORD`。

## 脚本

- `start.ps1` 仅在回环地址启动 API（默认 `127.0.0.1:8081`）。
- `start-stack.ps1` 启动 API 和 nginx，在 `127.0.0.1:8083` 提供 `frontend/`，
  并把 `/api/` 代理到 API。
- `stop-stack.ps1` 停止 nginx 和打包的 API 进程。
- `test-hurl.ps1` 检查或安装 Hurl，可用 `-StartPostgres` 启动 PostgreSQL，
  启动 API，并运行 `specs/hurl/` 下的全部文件。
- `bundle.ps1` 从源码 checkout 创建自包含 Windows ZIP。

## 完整本地验证

在解压后的发布目录执行：

```powershell
Copy-Item .env.example .env -ErrorAction SilentlyContinue
docker compose -p realworld-lua-release --env-file .env.example up -d --wait postgres
Get-Content .\sql\schema.sql | docker compose -p realworld-lua-release --env-file .env.example exec -T postgres psql -U postgres -d realworld
pwsh -File .\windows\start-stack.ps1
```

打开 `http://127.0.0.1:8083/`，使用 Conduit UI 注册用户、创建带标签的文章，
在全局 feed 和标签过滤中确认文章出现，然后删除文章。之后通过打包后的端点
运行 API 兼容性套件：

```powershell
pwsh -File .\windows\test-hurl.ps1 -NoStart -BaseUrl http://127.0.0.1:8081
pwsh -File .\windows\stop-stack.ps1
docker compose -p realworld-lua-release down
```

脚本默认只绑定回环地址。将栈放到网络上时，不要直接暴露开发端口。
