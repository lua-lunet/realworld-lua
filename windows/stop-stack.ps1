$Root = Split-Path -Parent $PSScriptRoot
$Target = Join-Path $Root 'target'
$NginxConfig = Join-Path $Target 'nginx-release.conf'
$nginx = Get-Command nginx -ErrorAction SilentlyContinue
if ($nginx -and (Test-Path -LiteralPath $NginxConfig)) {
    & $nginx.Source -p $Root -s stop -c $NginxConfig 2>$null
}
Get-CimInstance Win32_Process -Filter "Name = 'lunet-run.exe'" |
    Where-Object { $_.CommandLine -like "*$Root*server.lua*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -ErrorAction SilentlyContinue }
