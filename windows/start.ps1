param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]] $Arguments
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$Tag = $env:LUNET_TAG
if ([string]::IsNullOrWhiteSpace($Tag)) {
    $Runtime = Get-ChildItem -LiteralPath (Join-Path $Root ".lunet") -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { Join-Path $_.FullName "lunet-run.exe" } |
        Where-Object { Test-Path -LiteralPath $_ } |
        Sort-Object -Descending |
        Select-Object -First 1
} else {
    $Runtime = Join-Path $Root ".lunet\$Tag\lunet-run.exe"
}
if ([string]::IsNullOrWhiteSpace($Runtime) -or !(Test-Path -LiteralPath $Runtime)) {
    throw "Lunet runtime not found under $Root\.lunet; run make deps or the Windows setup step first"
}

Push-Location $Root
try {
    & $Runtime @Arguments (Join-Path $Root "server.lua")
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
