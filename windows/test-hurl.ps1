param(
    [string] $BaseUrl = 'http://127.0.0.1:8081',
    [string] $Uid = ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString()),
    [switch] $StartPostgres,
    [switch] $NoStart
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$LogDir = Join-Path $Root ".tmp\logs\hurl-$Uid"
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

function Invoke-Checked([string] $File, [string[]] $Arguments) {
    & $File @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$File failed with exit code $LASTEXITCODE"
    }
}

function Import-DotEnv([string] $Path) {
    if (!(Test-Path -LiteralPath $Path)) { return }
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.TrimStart().StartsWith('#')) { continue }
        $parts = $line -split '=', 2
        if ($parts.Count -eq 2 -and [string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($parts[0]))) {
            [Environment]::SetEnvironmentVariable($parts[0], $parts[1])
        }
    }
}

Import-DotEnv (Join-Path $Root '.env')
$env:PGHOST = if ($env:PGHOST) { $env:PGHOST } else { '127.0.0.1' }
$env:PGPORT = if ($env:PGPORT) { $env:PGPORT } else { '5432' }
$env:PGDATABASE = if ($env:PGDATABASE) { $env:PGDATABASE } else { 'realworld' }
$env:PGUSER = if ($env:PGUSER) { $env:PGUSER } else { 'postgres' }
$env:PGPASSWORD = if ($env:PGPASSWORD) { $env:PGPASSWORD } else { 'change-me' }
$env:JWT_SECRET = if ($env:JWT_SECRET) { $env:JWT_SECRET } else { 'local-hurl-test-secret' }
$env:LUNET_HOST = '127.0.0.1'
$env:LUNET_PORT = '8081'

$mise = Get-Command mise -ErrorAction SilentlyContinue
$winget = Get-Command winget -ErrorAction SilentlyContinue
$hurl = Get-Command hurl -ErrorAction SilentlyContinue
if ($hurl) {
    $Tool = $hurl.Source
    $ToolPrefix = @()
} elseif (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'hurl\hurl.exe')) {
    $Tool = Join-Path $env:ProgramFiles 'hurl\hurl.exe'
    $ToolPrefix = @()
} elseif ($mise) {
    Write-Output 'Hurl is not on PATH; installing the pinned mise toolchain.'
    Invoke-Checked $mise.Source @('trust', '--quiet')
    Invoke-Checked $mise.Source @('install', '--yes')
    $Tool = $mise.Source
    $ToolPrefix = @('exec', '--')
} elseif ($winget) {
    Write-Output 'Hurl is not installed; installing the official Hurl package with winget.'
    & $winget.Source @('install', '--id', 'Orange-OpenSource.Hurl', '--exact', '--accept-source-agreements', '--accept-package-agreements', '--silent')
    $installCode = $LASTEXITCODE
    $hurl = Get-Command hurl -ErrorAction SilentlyContinue
    if ($hurl) {
        $Tool = $hurl.Source
    } else {
        $Tool = (Get-ChildItem -LiteralPath (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages') -Filter 'hurl.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
        if ([string]::IsNullOrWhiteSpace($Tool) -and (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'hurl\hurl.exe'))) {
            $Tool = Join-Path $env:ProgramFiles 'hurl\hurl.exe'
        }
    }
    if ([string]::IsNullOrWhiteSpace($Tool)) { throw "Hurl installation failed with exit code $installCode and hurl.exe was not found" }
    $ToolPrefix = @()
} else {
    throw 'Hurl is not installed and neither mise nor winget is available.'
}

$version = (& $Tool @ToolPrefix '--version' | Out-String).Trim()
if ($version -notmatch '\b8\.') {
    throw "Hurl 8.x is required; found: $version"
}
Write-Output "Using $version"

if ($StartPostgres) {
    if (!(Get-Command docker -ErrorAction SilentlyContinue)) { throw '-StartPostgres requires Docker Desktop' }
    Push-Location $Root
    try {
        Invoke-Checked 'docker' @('compose', '-p', 'realworld-lua-hurl', '--env-file', '.env.example', 'up', '-d', '--wait', 'postgres')
        Get-Content -Raw (Join-Path $Root 'sql\schema.sql') | & docker compose -p realworld-lua-hurl --env-file .env.example exec -T postgres psql -U postgres -d realworld
        if ($LASTEXITCODE -ne 0) { throw 'PostgreSQL schema initialization failed' }
    } finally {
        Pop-Location
    }
}

$ServerProcess = $null
try {
    if (!$NoStart) {
        $Runtime = Join-Path $Root '.lunet\v0.21.6\lunet-run.exe'
        if (!(Test-Path -LiteralPath $Runtime)) {
            if (!$mise) { throw "Lunet v0.21.6 is missing at $Runtime and mise is unavailable" }
            $env:LUNET_ASSET = 'lunet-windows-amd64.zip'
            Invoke-Checked $mise.Source @('exec', '--', 'lua', 'scripts/lunet_fetch_release_v0.21.6.lua')
        }
        $stdout = Join-Path $LogDir 'server.stdout.log'
        $stderr = Join-Path $LogDir 'server.stderr.log'
        $ServerProcess = Start-Process -FilePath 'pwsh' -ArgumentList '-NoProfile', '-File', (Join-Path $PSScriptRoot 'start.ps1') -WorkingDirectory $Root -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
        $healthy = $false
        for ($i = 0; $i -lt 20; $i++) {
            Start-Sleep -Seconds 1
            try {
                $response = Invoke-WebRequest -Uri "$BaseUrl/health" -TimeoutSec 3
                if ($response.StatusCode -eq 200) { $healthy = $true; break }
            } catch {}
        }
        if (!$healthy) { throw 'Lunet demo did not become healthy' }
    }

    $Files = Get-ChildItem -LiteralPath (Join-Path $Root 'specs\hurl') -Filter '*.hurl' | Sort-Object Name
    if (!$Files) { throw 'No Hurl compatibility files found' }
    $Arguments = @('--test', '--jobs', '1', '--variable', "host=$BaseUrl", '--variable', "uid=$Uid") + @($Files.FullName)
    $ToolArguments = @($ToolPrefix) + @($Arguments)
    Invoke-Checked $Tool $ToolArguments
    Write-Output "Hurl compatibility suite passed against $BaseUrl"
} finally {
    if ($ServerProcess -and !$ServerProcess.HasExited) { Stop-Process -Id $ServerProcess.Id }
    Get-CimInstance Win32_Process -Filter "Name = 'lunet-run.exe'" |
        Where-Object { $_.CommandLine -like "*$Root*server.lua*" } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -ErrorAction SilentlyContinue }
    if ($ServerProcess) {
        Get-Content (Join-Path $LogDir 'server.stdout.log') -ErrorAction SilentlyContinue
        Get-Content (Join-Path $LogDir 'server.stderr.log') -ErrorAction SilentlyContinue
    }
}
