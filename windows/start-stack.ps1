param(
    [int] $BackendPort = 8081,
    [int] $FrontendPort = 8083
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Runtime = Join-Path $Root '.lunet\v0.21.6'
$Target = Join-Path $Root 'target'
$NginxConfig = Join-Path $Target 'nginx-release.conf'
$NginxPid = Join-Path $Target 'nginx.pid'

if (!(Test-Path -LiteralPath (Join-Path $Runtime 'lunet-run.exe'))) {
    throw "Lunet runtime not found at $Runtime"
}
if (!(Test-Path -LiteralPath (Join-Path $Root 'frontend\index.html'))) {
    throw "Frontend not found at $(Join-Path $Root 'frontend')"
}

$nginx = Get-Command nginx -ErrorAction SilentlyContinue
if (!$nginx) {
    throw 'nginx is required on PATH to run the bundled frontend stack'
}

foreach ($port in @($BackendPort, $FrontendPort)) {
    if (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue) {
        throw "Port $port is already in use; stop the existing stack before starting this one"
    }
}

New-Item -ItemType Directory -Force $Target | Out-Null
$NginxPrefixDirs = @(
    (Join-Path $Root 'logs'),
    (Join-Path $Root 'temp\client_body_temp'),
    (Join-Path $Root 'temp\proxy_temp'),
    (Join-Path $Root 'temp\fastcgi_temp'),
    (Join-Path $Root 'temp\uwsgi_temp'),
    (Join-Path $Root 'temp\scgi_temp')
)
New-Item -ItemType Directory -Force $NginxPrefixDirs | Out-Null
$rootSlashes = $Root.Replace('\', '/')
$targetSlashes = $Target.Replace('\', '/')
@"
pid $targetSlashes/nginx.pid;
error_log $targetSlashes/nginx-error.log;
events { worker_connections 1024; }
http {
  access_log $targetSlashes/nginx-access.log;
  upstream lunet_backend { server 127.0.0.1:$BackendPort; }
  types {
    text/html html;
    text/css css;
    application/javascript js mjs;
    application/json json;
    image/svg+xml svg;
    image/png png;
    image/jpeg jpg jpeg;
    image/x-icon ico;
  }
  default_type text/html;
  server {
    listen $FrontendPort;
    server_name localhost;
    root $rootSlashes/frontend;
    index index.html;
    location / { try_files `$uri `$uri/ /index.html; }
    location /api/ {
      proxy_pass http://lunet_backend;
      proxy_http_version 1.1;
      proxy_set_header Connection "";
      proxy_set_header Host `$host;
      proxy_set_header X-Forwarded-For `$proxy_add_x_forwarded_for;
    }
  }
}
"@ | Set-Content -LiteralPath $NginxConfig -Encoding utf8

$env:LUNET_HOST = '127.0.0.1'
$env:LUNET_PORT = $BackendPort.ToString()
$server = Start-Process -FilePath 'pwsh' -ArgumentList '-NoProfile', '-File', (Join-Path $PSScriptRoot 'start.ps1') -WorkingDirectory $Root -PassThru
& $nginx.Source -p $Root -t -c $NginxConfig
if ($LASTEXITCODE -ne 0) {
    if (!$server.HasExited) { Stop-Process -Id $server.Id }
    throw 'nginx configuration test failed'
}
Start-Process -FilePath $nginx.Source -ArgumentList '-p', $Root, '-c', $NginxConfig -WorkingDirectory $Root -WindowStyle Hidden | Out-Null
for ($i = 0; $i -lt 10; $i++) {
    Start-Sleep -Seconds 1
    if (Get-NetTCPConnection -LocalPort $FrontendPort -State Listen -ErrorAction SilentlyContinue) {
        Write-Output "Lunet backend listening on http://127.0.0.1:$BackendPort"
        Write-Output "Frontend listening on http://127.0.0.1:$FrontendPort"
        exit 0
    }
}
if (!$server.HasExited) { Stop-Process -Id $server.Id }
throw "nginx did not listen on port $FrontendPort"
