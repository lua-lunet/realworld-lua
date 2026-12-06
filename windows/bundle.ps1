$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$Tag = (Select-String -LiteralPath (Join-Path $Root "Makefile") -Pattern '^LUNET_TAG := (.+)$').Matches.Groups[1].Value.Trim()
if ([string]::IsNullOrWhiteSpace($Tag)) {
    throw "LUNET_TAG not found in Makefile"
}

$Runtime = Join-Path $Root ".lunet\$Tag\lunet-run.exe"
if (!(Test-Path -LiteralPath $Runtime)) {
    throw "Lunet runtime not found at $Runtime"
}

$Dist = Join-Path $Root "dist"
$Stage = Join-Path $Root "target\windows-package-$env:GITHUB_RUN_ID"
$Archive = Join-Path $Dist "realworld-conduit-windows-amd64.zip"
New-Item -ItemType Directory -Force -Path $Dist,$Stage | Out-Null

Copy-Item -LiteralPath (Join-Path $Root ".lunet") -Destination $Stage -Recurse -Force
Copy-Item -LiteralPath (Join-Path $Root "app") -Destination $Stage -Recurse -Force
Copy-Item -LiteralPath (Join-Path $Root "sql") -Destination $Stage -Recurse -Force
Copy-Item -LiteralPath (Join-Path $Root "server.lua") -Destination $Stage -Force
Copy-Item -LiteralPath (Join-Path $Root "index.html") -Destination $Stage -Force
Copy-Item -LiteralPath (Join-Path $Root ".env.example") -Destination $Stage -Force
Copy-Item -LiteralPath (Join-Path $Root "vanilla-pod-js") -Destination (Join-Path $Stage "frontend") -Recurse -Force
Copy-Item -LiteralPath (Join-Path $Root "windows") -Destination (Join-Path $Stage "windows") -Recurse -Force
New-Item -ItemType Directory -Force -Path (Join-Path $Stage "specs\hurl") | Out-Null
Get-ChildItem -LiteralPath (Join-Path $Root "specs\hurl") -File |
    Copy-Item -Destination (Join-Path $Stage "specs\hurl") -Force

$Entries = Get-ChildItem -LiteralPath $Stage -Force
Compress-Archive -Path $Entries.FullName -DestinationPath $Archive -CompressionLevel Optimal -Force
Write-Output "Created $Archive"
