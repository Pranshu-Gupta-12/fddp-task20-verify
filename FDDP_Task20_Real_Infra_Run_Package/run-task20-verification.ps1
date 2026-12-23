#Requires -Version 5.1
<#
.SYNOPSIS
  FDDP Task 20 real-infrastructure verification launcher (NS-81 to NS-86;
  Task 19 AE-55 for NS-86; optional AE-79) for a DISPOSABLE Docker Desktop
  machine. Same steps as run-task20-verification.sh (Linux/macOS/CI).

.DESCRIPTION
  Run A: a fresh compose project "fddp-ae20" (postgres, timescaledb, kafka;
         + minio with -IncludeAE79) and the UNCHANGED Task 19 alert-engine kit
         (AE-65 to AE-68 -> AE-55) against the Task 20 checkpoint; then down -v.
  Run B: a fresh compose project "fddp-ns20" (postgres, kafka, mailpit) and the
         NS kit (NS-81 to NS-85, S-1 to S-6); NS-86 is computed from Run B and
         Run A; then down -v.

  Both stacks come from the checkpoint's own tools/local-dev-stack compose
  file plus an override from this package that makes the network INTERNAL
  and removes every host port. The kits run inside a runner container with
  no Docker access; broker outages are requested through signal files and
  THIS script performs only "docker stop|start fddp-kafka" (and fddp-minio
  for AE-79) inside the current project.

  Steps:
    Preflight  checks only; changes nothing
    Build      builds the runner image fddp-task20-runner:1; pulls the service images
    RunA       Run A (fresh stack, kit, results, down -v)
    RunB       Run B (fresh stack, kit, results incl. NS-86, down -v)
    All        Preflight, Build, RunA, RunB (the default)
    Status     shows what exists
    Down       removes ONLY what this package created (asks first)
    Clean      Down + the runner image + work\

.EXAMPLE
  Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
  .\run-task20-verification.ps1

.EXAMPLE
  .\run-task20-verification.ps1 -Step Preflight
#>
[CmdletBinding()]
param(
  [ValidateSet('All', 'Preflight', 'Build', 'RunA', 'RunB', 'Status', 'Down', 'Clean')]
  [string]$Step = 'All',
  # Also run the optional audit kit in Run A (AE-79; never part of NS-86).
  [switch]$IncludeAE79,
  # Skip the "type YES" confirmations.
  [switch]$Yes,
  # RunB alone: the container-out folder of an earlier REAL Run A (or Task 19 package run) for NS-86.
  [string]$AE55From = '',
  # Refuse any Mailpit image whose digest differs (sha256:...).
  [string]$MailpitDigest = '',
  # Minutes before a run gives up on the runner container.
  [int]$RunTimeoutMinutes = 90
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$script:PreviousOutputEncoding = $null
try { $script:PreviousOutputEncoding = [Console]::OutputEncoding; [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

# ---------------------------------------------------------------------------
# Fixed values (the safety checks depend on them)
# ---------------------------------------------------------------------------
$Root = $PSScriptRoot
$RunnerImage = 'fddp-task20-runner:1'
$RunnerName = 'fddp-task20-runner'
$RunnerLabel = 'fddp-task20=runner'
$ProjA = 'fddp-ae20'
$ProjB = 'fddp-ns20'
$MinComposeVersion = [version]'2.24.4'
$MinEngineVersion = [version]'24.0'
$MailpitImage = 'axllent/mailpit:v1.31.3'
function Get-PackagePath([string]$Relative) { [string[]]$parts = @($Root) + ($Relative -split '[\\/]'); return [System.IO.Path]::Combine($parts) }
$CheckpointZip = Get-PackagePath 'inputs/feature-drift-platform-task20-a2-applied-pending-verification.zip'
$ComposeEntry = 'feature-drift-platform/tools/local-dev-stack/docker-compose.yml'
$ExpectedComposeHash = '878eb5c6e2ead86f618bff54e3023164ce74eebedb71a97dd12b62eedada673e'
$MinioDockerfileEntry = 'feature-drift-platform/tools/local-dev-stack/minio/Dockerfile'
$ExpectedMinioDockerfileHash = '1a809b6ecaf84a1bd1d35632935fc9e28f97651e10e632466b8f8b9ab217b033'
$WorkDir = Get-PackagePath 'work'
$BaseCompose = Get-PackagePath 'work/compose-base/docker-compose.yml'
$RunsDir = Get-PackagePath 'results/runs'
$ExpectedHashes = [ordered]@{
  'inputs/feature-drift-platform-task20-a2-applied-pending-verification.zip' = 'a4e6d16c8a3267545ba6a9abfade018e944c89e4a2c89986bb654a7dec13617d'
  'inputs/alert-engine-real-infra-verification-kit.zip'                      = '5834299fdea28d3a09321c7e3b5a699ae8d71ed44e83ceab4bcef50ed63b381d'
  'inputs/audit-real-infra-verification-kit.zip'                             = '786cf386276ddb65763d8fc25ca5cea85185880de52e342b01277ecc37a2d5e5'
}
$Services = [ordered]@{
  postgres    = @{ Container = 'fddp-postgres'; Image = 'postgres:16-alpine' }
  timescaledb = @{ Container = 'fddp-timescaledb'; Image = 'timescale/timescaledb:2.15.2-pg16' }
  kafka       = @{ Container = 'fddp-kafka'; Image = 'apache/kafka:3.7.0' }
  redis       = @{ Container = 'fddp-redis'; Image = 'redis:7-alpine' }
  minio       = @{ Container = 'fddp-minio'; Image = 'fddp-local/minio:RELEASE.2024-07-16T23-46-41Z' }
  mailpit     = @{ Container = 'fddp-mailpit'; Image = $MailpitImage }
}
$SecretsA = @('FDDP_NS20_PG_ADMIN_PASSWORD', 'FDDP_NS20_TS_ADMIN_PASSWORD', 'FDDP_NS20_APP_PASSWORD', 'FDDP_NS20_METRICS_APP_PASSWORD',
  'FDDP_NS20_ALERT_RELAY_PASSWORD', 'FDDP_NS20_AUDIT_RELAY_PASSWORD', 'FDDP_NS20_AUDIT_WRITER_PASSWORD', 'FDDP_NS20_MINIO_ROOT_PASSWORD')
$SecretsB = @('FDDP_NS20_PG_ADMIN_PASSWORD', 'FDDP_NS20_APP_PASSWORD', 'FDDP_NS20_ALERT_RELAY_PASSWORD', 'FDDP_NS20_NOTIFICATION_RELAY_PASSWORD')
$AllSecrets = @($SecretsA + $SecretsB + @('FDDP_NS20_REDIS_PASSWORD') | Select-Object -Unique)

$script:CommandLog = New-Object System.Collections.Generic.List[string]
$script:RunDir = $null
$script:RcA = $null
$script:RcB = $null

function Write-Section([string]$Text) { Write-Host ''; Write-Host "=== $Text" -ForegroundColor Cyan }
function Write-Ok([string]$Text) { Write-Host "  [OK]    $Text" -ForegroundColor Green }
function Write-Warn([string]$Text) { Write-Host "  [WARN]  $Text" -ForegroundColor Yellow }
function Write-Bad([string]$Text) { Write-Host "  [STOP]  $Text" -ForegroundColor Red }
function Write-Info([string]$Text) { Write-Host "          $Text" }
function Stop-Launcher([string]$Text) { Write-Bad $Text; throw "Stopped: $Text" }

# Native command wrapper (Windows PowerShell 5.1 turns native stderr into
# errors when $ErrorActionPreference is Stop). Arguments never hold a secret.
function Invoke-Docker {
  param([string[]]$Arguments, [switch]$Stream, [switch]$NoLog, [string]$LogFile)
  if (-not $NoLog) { $script:CommandLog.Add('docker ' + ($Arguments -join ' ')) }
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  $lines = New-Object System.Collections.Generic.List[string]
  try {
    & docker @Arguments 2>&1 | ForEach-Object {
      $l = "$_"
      $lines.Add($l)
      if ($Stream) { Write-Host "    $(Protect-Text $l)" }
    }
    $code = $LASTEXITCODE
  } finally { $ErrorActionPreference = $old }
  if ($LogFile) { Add-Content -LiteralPath $LogFile -Value ($lines | ForEach-Object { Protect-Text $_ }) -Encoding UTF8 }
  return [pscustomobject]@{ Code = $code; Lines = $lines.ToArray(); Text = ($lines -join "`n") }
}

function Get-OverrideFile([string]$Project) { if ($Project -eq $ProjA) { return Get-PackagePath 'compose/ae20-isolated.override.yml' } else { return Get-PackagePath 'compose/ns20-isolated.override.yml' } }
function Get-ComposeArgs([string]$Project) { return @('compose', '-p', $Project, '-f', $BaseCompose, '-f', (Get-OverrideFile $Project)) }
function Get-Sha256([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }

function Confirm-Plan([string[]]$Lines) {
  Write-Host ''
  Write-Host '  About to perform:' -ForegroundColor White
  foreach ($l in $Lines) { Write-Host "    $l" }
  if ($Yes) { Write-Info '(-Yes given: not asking)'; return }
  $answer = Read-Host '  Type YES to continue'
  if ($answer -cne 'YES') { throw 'Cancelled by the user (nothing was changed by this step).' }
}

# ---------------------------------------------------------------------------
# Per-run secrets: generated in this process only, passed to containers by NAME
# ---------------------------------------------------------------------------
function New-LocalPassword {
  $chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  $out = New-Object System.Text.StringBuilder
  $buf = New-Object byte[] 1
  while ($out.Length -lt 28) {
    $rng.GetBytes($buf)
    if ($buf[0] -lt 248) { [void]$out.Append($chars[$buf[0] % 62]) }
  }
  $rng.Dispose()
  return $out.ToString()
}
function Initialize-Secrets([string[]]$Names) {
  foreach ($n in $Names) { [Environment]::SetEnvironmentVariable($n, (New-LocalPassword), 'Process') }
  Write-Ok "generated $($Names.Count) per-run passwords (values not shown; this process only)"
}
function Clear-Secrets { foreach ($n in $AllSecrets) { [Environment]::SetEnvironmentVariable($n, $null, 'Process') } }
function Protect-Text([string]$Text) {
  foreach ($n in $AllSecrets) {
    $v = [Environment]::GetEnvironmentVariable($n, 'Process')
    if ($v -and $v.Length -ge 8) { $Text = $Text.Replace($v, "[REDACTED:$n]") }
  }
  return $Text
}

function Invoke-WithComposeEnv([scriptblock]$Body) {
  $set = [ordered]@{
    POSTGRES_USER = 'fddp_dev'; POSTGRES_DB = 'fddp'; POSTGRES_PASSWORD = $env:FDDP_NS20_PG_ADMIN_PASSWORD
    TIMESCALE_USER = 'fddp_dev'; TIMESCALE_DB = 'fddp_metrics'; TIMESCALE_PASSWORD = $env:FDDP_NS20_TS_ADMIN_PASSWORD
    MINIO_ROOT_USER = 'fddp_dev'; MINIO_ROOT_PASSWORD = $env:FDDP_NS20_MINIO_ROOT_PASSWORD; REDIS_PASSWORD = $env:FDDP_NS20_REDIS_PASSWORD
    POSTGRES_PORT = $null; TIMESCALE_PORT = $null; KAFKA_PORT = $null; REDIS_PORT = $null; MINIO_API_PORT = $null; MINIO_CONSOLE_PORT = $null
    COMPOSE_FILE = $null; COMPOSE_PROJECT_NAME = $null; COMPOSE_PROFILES = $null; COMPOSE_ENV_FILES = $null
  }
  foreach ($k in @('POSTGRES_PASSWORD', 'TIMESCALE_PASSWORD', 'MINIO_ROOT_PASSWORD', 'REDIS_PASSWORD')) { if (-not $set[$k]) { $set[$k] = 'unset-preflight-only' } }
  $saved = @{}
  foreach ($k in $set.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k, 'Process') }
  try {
    foreach ($k in $set.Keys) { [Environment]::SetEnvironmentVariable($k, $set[$k], 'Process') }
    & $Body
  } finally {
    foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k], 'Process') }
  }
}

# ---------------------------------------------------------------------------
# Package and stack inspection
# ---------------------------------------------------------------------------
function Test-PackageIntegrity {
  $sums = Get-PackagePath 'SHA256SUMS.txt'
  if (-not (Test-Path -LiteralPath $sums)) { Stop-Launcher 'SHA256SUMS.txt is missing: re-extract the package ZIP.' }
  $bad = @(); $count = 0
  foreach ($line in Get-Content -LiteralPath $sums) {
    if ($line -notmatch '^([0-9a-f]{64})  (.+)$') { continue }
    $rel = $Matches[2]; $p = Get-PackagePath $rel; $count++
    if (-not (Test-Path -LiteralPath $p)) { $bad += "missing: $rel"; continue }
    if ((Get-Sha256 $p) -ne $Matches[1]) { $bad += "changed: $rel" }
  }
  foreach ($rel in $ExpectedHashes.Keys) {
    $p = Get-PackagePath $rel
    if (-not (Test-Path -LiteralPath $p)) { $bad += "missing: $rel" } elseif ((Get-Sha256 $p) -ne $ExpectedHashes[$rel]) { $bad += "WRONG SHA-256: $rel" }
  }
  if ($bad.Count) { foreach ($b in $bad) { Write-Bad $b }; Stop-Launcher 'The package does not match SHA256SUMS.txt. Re-extract the original ZIP (do not edit or convert line endings).' }
  Write-Ok "package intact: $count files match SHA256SUMS.txt; the three input archives have their pinned SHA-256"
}

function Expand-BaseCompose {  # the compose file and (r5) the MinIO build context next to it, both pinned
  $minioDf = Join-Path (Join-Path (Split-Path $BaseCompose) 'minio') 'Dockerfile'
  if ((Test-Path -LiteralPath $BaseCompose) -and (Test-Path -LiteralPath $minioDf)) {
    if (((Get-Sha256 $BaseCompose) -eq $ExpectedComposeHash) -and ((Get-Sha256 $minioDf) -eq $ExpectedMinioDockerfileHash)) { return }
  }
  foreach ($f in @($BaseCompose, $minioDf)) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
  New-Item -ItemType Directory -Force -Path (Split-Path $minioDf) | Out-Null
  Add-Type -AssemblyName System.IO.Compression
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [System.IO.Compression.ZipFile]::OpenRead($CheckpointZip)
  try {
    $entry = $zip.Entries | Where-Object { $_.FullName -eq $ComposeEntry } | Select-Object -First 1
    if (-not $entry) { Stop-Launcher "the checkpoint ZIP has no $ComposeEntry" }
    [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $BaseCompose, $true)
    $dfEntry = $zip.Entries | Where-Object { $_.FullName -eq $MinioDockerfileEntry } | Select-Object -First 1
    if (-not $dfEntry) { Stop-Launcher "the checkpoint ZIP has no $MinioDockerfileEntry" }
    [System.IO.Compression.ZipFileExtensions]::ExtractToFile($dfEntry, $minioDf, $true)
  } finally { $zip.Dispose() }
  if ((Get-Sha256 $BaseCompose) -ne $ExpectedComposeHash) { Stop-Launcher 'the extracted compose file does not have the pinned SHA-256' }
  if ((Get-Sha256 $minioDf) -ne $ExpectedMinioDockerfileHash) { Stop-Launcher 'the extracted MinIO Dockerfile does not have the pinned SHA-256' }
}

function Get-ContainerInfo([string]$Name, [string]$Network = '') {
  $r = Invoke-Docker -Arguments @('inspect', '--type', 'container', $Name) -NoLog
  if ($r.Code -ne 0) { return $null }
  $c = @($r.Text | ConvertFrom-Json)[0]
  $labels = $c.Config.Labels
  $project = $null; $runner = $false
  if ($labels -and ($labels.PSObject.Properties.Name -contains 'com.docker.compose.project')) { $project = $labels.'com.docker.compose.project' }
  if ($labels -and ($labels.PSObject.Properties.Name -contains 'fddp-task20')) { $runner = ($labels.'fddp-task20' -eq 'runner') }
  $health = $null
  if ($c.State.PSObject.Properties.Name -contains 'Health' -and $c.State.Health) { $health = $c.State.Health.Status }
  $ip = $null
  if ($Network -and $c.NetworkSettings.Networks.PSObject.Properties.Name -contains $Network) { $ip = $c.NetworkSettings.Networks.$Network.IPAddress }
  return [pscustomobject]@{ Name = $Name; Project = $project; Status = $c.State.Status; Running = [bool]$c.State.Running; Health = $health
    Image = $c.Config.Image; ImageId = $c.Image; Ip = $ip; RunnerLabel = $runner; ExitCode = $c.State.ExitCode }
}

function Get-ProjectObjects([string]$Kind, [string]$Project) {
  $r = Invoke-Docker -Arguments @($Kind, 'ls', '-q', '--filter', "label=com.docker.compose.project=$Project") -NoLog
  return , @($r.Lines | Where-Object { $_ -match '\S' })
}

function Get-ComposeVersion {
  $r = Invoke-Docker -Arguments @('compose', 'version', '--short') -NoLog
  if ($r.Code -ne 0) { return $null }
  $t = (($r.Lines | Select-Object -First 1).Trim() -replace '^v', '') -split '[-+]'
  try { return [version]$t[0] } catch { return $null }
}

function Test-MergedConfig([string]$Project) {
  $cfg = Invoke-WithComposeEnv { Invoke-Docker -Arguments ((Get-ComposeArgs $Project) + @('config', '--format', 'json')) -NoLog }
  if ($cfg.Code -ne 0) { Stop-Launcher "docker compose config failed for $Project" }
  $json = ($cfg.Lines | Where-Object { $_ -notmatch '^(time=|WARN|level=)' }) -join "`n"
  $model = $json | ConvertFrom-Json   # holds passwords: memory only, never printed or saved
  $published = @()
  foreach ($sp in $model.services.PSObject.Properties) {
    if ($sp.Value.PSObject.Properties.Name -contains 'ports') { foreach ($p in @($sp.Value.ports)) { if ($p) { $published += $sp.Name } } }
  }
  $internal = $false
  if ($model.PSObject.Properties.Name -contains 'networks' -and $model.networks.PSObject.Properties.Name -contains 'default') {
    $n = $model.networks.default
    if ($n -and $n.PSObject.Properties.Name -contains 'internal') { $internal = [bool]$n.internal }
  }
  $model = $null; $json = $null; $cfg = $null
  if ($published.Count) { Stop-Launcher "the merged configuration of $Project would publish ports for: $($published -join ', ')" }
  if (-not $internal) { Stop-Launcher "the merged configuration of $Project does not make the network internal" }
  Write-Ok "$Project`: merged compose configuration publishes no host port; the default network is internal"
}

# ---------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------
function Invoke-Preflight {
  Write-Section 'Preflight (checks only; nothing is changed)'
  Write-Ok "PowerShell $($PSVersionTable.PSVersion)"
  Test-PackageIntegrity
  if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Stop-Launcher 'docker is not on PATH: install Docker Desktop and open a NEW PowerShell window.' }
  if ($env:DOCKER_HOST -and ($env:DOCKER_HOST -notmatch '^(npipe|unix)://')) { Stop-Launcher 'DOCKER_HOST points to a remote engine. This package only runs against the local Docker Desktop engine.' }
  $ctx = Invoke-Docker -Arguments @('context', 'inspect', '--format', '{{.Endpoints.docker.Host}}') -NoLog
  $endpoint = ($ctx.Lines | Select-Object -First 1)
  if ($ctx.Code -ne 0 -or -not $endpoint -or ($endpoint -notmatch '^(npipe|unix)://')) { Stop-Launcher "the current Docker context is not a local engine (endpoint: '$endpoint')." }
  Write-Ok "Docker context endpoint is local: $endpoint"
  $info = Invoke-Docker -Arguments @('info', '--format', '{{.OSType}}|{{.ServerVersion}}|{{.MemTotal}}|{{.NCPU}}') -NoLog
  if ($info.Code -ne 0) { Stop-Launcher 'Docker is not running (docker info failed). Start Docker Desktop.' }
  $parts = (($info.Lines | Where-Object { $_ -match '\|' } | Select-Object -First 1) -split '\|')
  if ($parts.Count -lt 4 -or $parts[0] -ne 'linux') { Stop-Launcher 'Docker is in Windows-containers mode: switch Docker Desktop to Linux containers.' }
  $ev = $null; try { $ev = [version](($parts[1] -split '[-+]')[0]) } catch { }
  if (-not $ev -or $ev -lt $MinEngineVersion) { Stop-Launcher "Docker Engine $($parts[1]) is older than 24" }
  $memGb = [math]::Round(([double]$parts[2]) / 1GB, 1)
  Write-Ok "Docker Engine $($parts[1]), $($parts[3]) CPUs, $memGb GB memory"
  if ($memGb -lt 7.5) { Write-Warn 'less than 8 GB of memory for Docker: Kafka plus the builds may be slow or fail' }
  $cv = Get-ComposeVersion
  if (-not $cv) { Stop-Launcher "'docker compose' is not available. Update Docker Desktop." }
  if ($cv -lt $MinComposeVersion) { Stop-Launcher "Docker Compose $cv is too old (need $MinComposeVersion or later for !reset)." }
  Write-Ok "Docker Compose $cv (>= $MinComposeVersion)"
  $drive = (Get-Item -LiteralPath $Root).PSDrive
  if ($drive -and $drive.Free -lt 2GB) { Stop-Launcher 'less than 2 GB free next to the package' }
  foreach ($svc in $Services.Keys) {
    $c = Get-ContainerInfo $Services[$svc].Container
    if ($c) { Stop-Launcher "a container named $($c.Name) already exists (compose project '$($c.Project)'). It is NOT touched by this package: remove it yourself, or run -Step Down if it is from $ProjA/$ProjB." }
  }
  if (Get-ContainerInfo $RunnerName) { Stop-Launcher "a container named $RunnerName exists: run -Step Down first" }
  foreach ($p in @($ProjA, $ProjB)) {
    if ((Get-ProjectObjects 'volume' $p).Count) { Stop-Launcher "volumes of $p already exist: run -Step Down first (the runs need FRESH stacks)" }
    if ((Get-ProjectObjects 'network' $p).Count) { Stop-Launcher "a network of $p already exists: run -Step Down first" }
  }
  Write-Ok "no fddp-* containers and no $ProjA / $ProjB volumes or networks exist"
  Expand-BaseCompose
  Write-Ok "compose file extracted from the checkpoint (SHA-256 $($ExpectedComposeHash.Substring(0, 12))...)"
  Test-MergedConfig $ProjA
  Test-MergedConfig $ProjB
  $m = Invoke-Docker -Arguments @('manifest', 'inspect', $Services['kafka'].Image) -NoLog
  if ($m.Code -eq 0) { Write-Ok 'registry reachable (apache/kafka:3.7.0 manifest)' } else { Write-Warn "could not inspect a registry manifest: -Step Build needs Docker Hub access" }
  Write-Ok 'preflight passed'
}

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------
function Test-MailpitDigest {
  $dg = Invoke-Docker -Arguments @('image', 'inspect', '--format', '{{json .RepoDigests}}', $MailpitImage) -NoLog
  Write-Info "Mailpit $MailpitImage RepoDigests: $($dg.Lines | Select-Object -First 1)"
  if ($MailpitDigest) {
    if ($dg.Text -notlike "*$MailpitDigest*") { Stop-Launcher 'the Mailpit image digest is not the pinned -MailpitDigest' }
    Write-Ok 'Mailpit image digest matches -MailpitDigest'
  }
}

function Invoke-Build {
  Write-Section "Build: runner image $RunnerImage and the service images"
  Test-PackageIntegrity
  $imgs = @($Services['postgres'].Image, $Services['timescaledb'].Image, $Services['kafka'].Image, $MailpitImage)
  $plan = @(
    "docker build -f runner\Dockerfile -t $RunnerImage --label $RunnerLabel <package folder>",
    '  (pulls golang:1.24.7-bookworm and python:3.12.11-slim-bookworm; Debian packages, numpy/scipy, Go modules; verifies the inputs)',
    "docker pull $($imgs -join ' ')"
  )
  if ($IncludeAE79) { $plan += "docker build -t $($Services['minio'].Image) work\compose-base\minio   (MinIO from its official source, pinned commit; a few minutes)" }
  Confirm-Plan $plan
  New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
  $log = Join-Path $WorkDir 'build.log'
  Set-Content -LiteralPath $log -Value '' -Encoding UTF8
  $r = Invoke-Docker -Arguments @('build', '-f', (Get-PackagePath 'runner/Dockerfile'), '-t', $RunnerImage, '--label', $RunnerLabel, $Root) -Stream -LogFile $log
  if ($r.Code -ne 0) { Stop-Launcher "docker build failed (exit $($r.Code)); see work\build.log" }
  foreach ($i in $imgs) { $p = Invoke-Docker -Arguments @('pull', '-q', $i); if ($p.Code -ne 0) { Stop-Launcher "docker pull $i failed" } }
  if ($IncludeAE79) {  # r5: minio/minio is no longer distributed; build the same release from source
    Expand-BaseCompose
    $mlog = Join-Path $WorkDir 'minio-build.log'
    Set-Content -LiteralPath $mlog -Value '' -Encoding UTF8
    $mb = Invoke-Docker -Arguments @('build', '-t', $Services['minio'].Image, (Join-Path (Split-Path $BaseCompose) 'minio')) -Stream -LogFile $mlog
    if ($mb.Code -ne 0) { Stop-Launcher "building MinIO from source failed (exit $($mb.Code)); see work\minio-build.log" }
  }
  Test-MailpitDigest
  Write-Ok "built $RunnerImage; service images present"
}

# ---------------------------------------------------------------------------
# Runs
# ---------------------------------------------------------------------------
function Get-KafkaTopics {
  $t = Invoke-Docker -Arguments @('exec', 'fddp-kafka', '/opt/kafka/bin/kafka-topics.sh', '--bootstrap-server', 'localhost:9092', '--list') -NoLog
  return , @($t.Lines | Where-Object { $_ -match '^[A-Za-z0-9._-]+$' })
}

function Get-StackVersions([string]$Project, [string[]]$Svcs) {
  $net = "$Project`_default"
  $lines = New-Object System.Collections.Generic.List[string]
  $lines.Add("# Collected on the host by run-task20-verification.ps1 at $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')) UTC")
  $lines.Add("project $Project")
  $dv = Invoke-Docker -Arguments @('version', '--format', '{{.Server.Version}} {{.Server.Os}}/{{.Server.Arch}}') -NoLog
  $lines.Add("docker engine $($dv.Lines | Select-Object -First 1)")
  $lines.Add("docker compose $(Get-ComposeVersion)")
  foreach ($svc in $Svcs) {
    $c = Get-ContainerInfo $Services[$svc].Container $net
    if ($c) { $lines.Add("container $($c.Name) image=$($c.Image) ip=$($c.Ip) imageId=$($c.ImageId) project=$($c.Project)") }
    $ri = Invoke-Docker -Arguments @('image', 'inspect', '--format', '{{json .RepoDigests}}', $Services[$svc].Image) -NoLog
    $lines.Add("image $($Services[$svc].Image) repoDigests=$($ri.Lines | Select-Object -First 1)")
  }
  $kv = Invoke-Docker -Arguments @('exec', 'fddp-kafka', '/opt/kafka/bin/kafka-topics.sh', '--version') -NoLog
  $lines.Add("kafka (inside fddp-kafka): $(($kv.Lines | Where-Object { $_ -match '\d' } | Select-Object -Last 1))")
  $pv = Invoke-Docker -Arguments @('exec', 'fddp-postgres', 'postgres', '--version') -NoLog
  $lines.Add("fddp-postgres: $($pv.Lines | Select-Object -First 1)")
  $ni = Invoke-Docker -Arguments @('network', 'inspect', '-f', '{{.Internal}}', $net) -NoLog
  $lines.Add("network $net internal=$($ni.Lines | Select-Object -First 1)")
  return , $lines.ToArray()
}

function Remove-Runner {
  $old = Get-ContainerInfo $RunnerName
  if ($old) {
    if (-not $old.RunnerLabel) { Stop-Launcher "$RunnerName exists and was not created by this package" }
    [void](Invoke-Docker -Arguments @('rm', '-f', $RunnerName))
  }
}

function Remove-Project([string]$Project) {
  if ($Project -ne $ProjA -and $Project -ne $ProjB) { Stop-Launcher "refusing to remove project '$Project'" }
  Expand-BaseCompose
  $r = Invoke-WithComposeEnv { Invoke-Docker -Arguments ((Get-ComposeArgs $Project) + @('down', '-v', '--remove-orphans')) }
  if ($r.Code -ne 0) { Write-Warn "docker compose down -v for $Project reported exit $($r.Code)" }
}

function Invoke-RunnerExec([string]$Command) { return Invoke-Docker -Arguments @('exec', $RunnerName, 'sh', '-c', $Command) -NoLog }

function New-RunDir {
  if ($script:RunDir) { return }
  $script:RunDir = Join-Path $RunsDir ((Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ'))
  New-Item -ItemType Directory -Force -Path $script:RunDir | Out-Null
}

function Invoke-Runner([string]$Run, [string]$Project, [string[]]$Svcs, [string[]]$Names, [string]$AE55Src) {
  $out = Join-Path $script:RunDir $Run
  New-Item -ItemType Directory -Force -Path $out | Out-Null
  $topics = Get-KafkaTopics
  $versions = (Get-StackVersions $Project $Svcs) + @("# topics before the run: $(if ($topics.Count) { $topics -join ' ' } else { '(none)' })")
  Set-Content -LiteralPath (Join-Path $out 'versions.txt') -Value $versions -Encoding UTF8
  $createArgs = @('create', '--name', $RunnerName, '--label', $RunnerLabel, '--network', "$Project`_default", '--cap-drop', 'ALL',
    '--security-opt', 'no-new-privileges', '--tmpfs', '/ns20/priv:rw,nosuid,nodev,size=256m,uid=10001,gid=10001,mode=0700',
    '-e', "FDDP_NS20_INCLUDE_AE79=$(if ($IncludeAE79) { '1' } else { '0' })")
  foreach ($n in $Names) { $createArgs += @('-e', $n) }   # names only: docker reads the values from this process
  if ($Run -eq 'run-b') { $createArgs += @('--mount', "type=volume,src=$Project`_mailpit-tls,dst=/ns20/mailpit-tls") }
  $createArgs += @($RunnerImage, $Run)
  $hostLog = Join-Path $out 'service-control-host.log'
  $stopped = @{}; $printed = 0; $exitCode = $null
  try {
    Remove-Runner
    $cr = Invoke-Docker -Arguments $createArgs
    if ($cr.Code -ne 0) { Stop-Launcher ('docker create failed: ' + (($cr.Lines | Select-Object -Last 2) -join ' ')) }
    $cp = Invoke-Docker -Arguments @('cp', (Join-Path $out 'versions.txt'), "$RunnerName`:/ns20/in/versions.txt")
    if ($cp.Code -ne 0) { Stop-Launcher 'docker cp of versions.txt failed' }
    # Docker Desktop's "docker cp" keeps Windows line endings: the entrypoint strips CR (tr -d '\r') when it reads versions.txt.
    if ($Run -eq 'run-b' -and $AE55Src -and (Test-Path -LiteralPath (Join-Path $AE55Src 'summary.json'))) {
      $cp = Invoke-Docker -Arguments @('cp', ($AE55Src.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar + '.'), "$RunnerName`:/ns20/in/run-a")
      if ($cp.Code -ne 0) { Stop-Launcher 'docker cp of the Run A evidence failed' }
      Write-Info "Run A evidence for NS-86 copied from $AE55Src"
    }
    $st = Invoke-Docker -Arguments @('start', $RunnerName)
    if ($st.Code -ne 0) { Stop-Launcher 'docker start of the runner failed' }
    Write-Section "$Run`: the kit is running inside $RunnerName (10-30 minutes; do not close this window)"
    $deadline = (Get-Date).AddMinutes($RunTimeoutMinutes)
    while ($true) {
      $logs = Invoke-Docker -Arguments @('logs', $RunnerName) -NoLog
      for ($i = $printed; $i -lt $logs.Lines.Count; $i++) { Write-Host ('  | ' + (Protect-Text $logs.Lines[$i])) }
      $printed = $logs.Lines.Count
      $info = Get-ContainerInfo $RunnerName
      if (-not $info -or -not $info.Running) { break }
      $ls = Invoke-RunnerExec 'ls -1 /ns20/signals 2>/dev/null'
      foreach ($f in @($ls.Lines | Where-Object { $_ -match '^[0-9]+-[0-9]+\.req$' })) {
        $id = $f -replace '\.req$', ''
        $req = (Invoke-RunnerExec "cat /ns20/signals/$id.req").Lines | Select-Object -First 1
        $rc = 64
        if ($req -match '^(stop|start) (kafka|minio)$' -and ($Matches[2] -eq 'kafka' -or ($IncludeAE79 -and $Run -eq 'run-a'))) {
          $action = $Matches[1]; $target = "fddp-$($Matches[2])"
          $ti = Get-ContainerInfo $target
          if ($ti -and $ti.Project -eq $Project) {
            Write-Host "  >> runner requested: $action $target" -ForegroundColor Magenta
            $res = Invoke-Docker -Arguments @($action, $target)
            $rc = $res.Code
            if ($action -eq 'stop' -and $rc -eq 0) { $stopped[$target] = $true }
            if ($action -eq 'start' -and $rc -eq 0) { $stopped.Remove($target) }
          }
        } else { Write-Warn "refused a runner request that is not on the allowlist: '$req'" }
        Add-Content -LiteralPath $hostLog -Encoding UTF8 -Value "$((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')) request $id '$req' -> exit $rc"
        [void](Invoke-RunnerExec "mv /ns20/signals/$id.req /ns20/signals/$id.taken && printf %s $rc > /ns20/signals/$id.done")
      }
      if ((Get-Date) -gt $deadline) { Write-Warn "the run exceeded $RunTimeoutMinutes minutes: stopping the runner"; [void](Invoke-Docker -Arguments @('stop', $RunnerName)); break }
      Start-Sleep -Seconds 2
    }
    $final = Get-ContainerInfo $RunnerName
    if ($final) { $exitCode = $final.ExitCode }
  } finally {
    foreach ($t in @($stopped.Keys)) { Write-Warn "restarting $t, which the run left stopped"; [void](Invoke-Docker -Arguments @('start', $t)) }
    $info = Get-ContainerInfo $RunnerName
    if ($info) {
      if ($info.Running) { [void](Invoke-Docker -Arguments @('stop', $RunnerName)) }
      $logs = Invoke-Docker -Arguments @('logs', $RunnerName) -NoLog
      Set-Content -LiteralPath (Join-Path $out 'console.log') -Encoding UTF8 -Value (Protect-Text $logs.Text)
      [void](Invoke-Docker -Arguments @('cp', "$RunnerName`:/ns20/out/.", (Join-Path $out 'container-out')))
      [void](Invoke-Docker -Arguments @('rm', $RunnerName))
    }
  }
  return $exitCode
}

function Test-StackHealthy([string]$Project, [string[]]$Svcs) {
  foreach ($svc in $Svcs) {
    $c = Get-ContainerInfo $Services[$svc].Container
    if (-not $c -or $c.Health -ne 'healthy' -or $c.Project -ne $Project) { Remove-Project $Project; Stop-Launcher "$($Services[$svc].Container) is not healthy in $Project" }
  }
  Write-Ok "stack healthy: $($Svcs -join ', ')"
}

function Invoke-RunA {
  Write-Section "Run A: Task 19 AE-65..AE-68 (AE-55) on a fresh stack $ProjA"
  Invoke-Preflight
  if ((Invoke-Docker -Arguments @('image', 'inspect', $RunnerImage) -NoLog).Code -ne 0) { Stop-Launcher 'the runner image does not exist: run -Step Build first' }
  New-RunDir
  Initialize-Secrets ($SecretsA + @('FDDP_NS20_REDIS_PASSWORD'))
  $svcs = @('postgres', 'timescaledb', 'kafka'); if ($IncludeAE79) { $svcs += 'minio' }
  Confirm-Plan @(
    "docker compose -p $ProjA -f work\compose-base\docker-compose.yml -f compose\ae20-isolated.override.yml up -d --wait $($svcs -join ' ')",
    '  (internal network, no host ports, per-run passwords)',
    "docker create/start $RunnerName (run-a) on $ProjA`_default; answer its stop/start kafka requests (AE-68)",
    "afterwards: results\runs\$(Split-Path $script:RunDir -Leaf)\run-a and docker compose -p $ProjA down -v"
  )
  $r = Invoke-WithComposeEnv { Invoke-Docker -Arguments ((Get-ComposeArgs $ProjA) + @('up', '-d', '--wait', '--wait-timeout', '300') + $svcs) -Stream }
  if ($r.Code -ne 0) { Remove-Project $ProjA; Stop-Launcher "docker compose up failed (exit $($r.Code))" }
  Test-StackHealthy $ProjA $svcs
  $pre = @(Get-KafkaTopics | Where-Object { @('predictions.raw', 'drift.metrics.computed', 'alerts.triggered') -contains $_ })
  if ($pre.Count) { Remove-Project $ProjA; Stop-Launcher "the broker is not fresh (has: $($pre -join ', '))" }
  try { $script:RcA = Invoke-Runner 'run-a' $ProjA $svcs $SecretsA '' } finally { Remove-Project $ProjA; Write-Ok "$ProjA removed (down -v)" }
  Write-Info "Run A runner exit code: $($script:RcA) (0 = AE-55 PASS; 1 = FAIL; 2 = NOT RUN)"
}

function Invoke-RunB {
  Write-Section "Run B: NS-81..NS-85 (and NS-86) on a fresh stack $ProjB"
  Invoke-Preflight
  if ((Invoke-Docker -Arguments @('image', 'inspect', $RunnerImage) -NoLog).Code -ne 0) { Stop-Launcher 'the runner image does not exist: run -Step Build first' }
  Test-MailpitDigest
  New-RunDir
  $src = ''
  if ($AE55From) { $src = (Resolve-Path -LiteralPath $AE55From).Path }
  elseif (Test-Path -LiteralPath ([System.IO.Path]::Combine($script:RunDir, 'run-a', 'container-out', 'summary.json'))) { $src = [System.IO.Path]::Combine($script:RunDir, 'run-a', 'container-out') }
  if (-not $src) { Write-Warn 'no Run A evidence: NS-86 will be NOT RUN unless -AE55From <container-out of a real Run A> is given' }
  Initialize-Secrets ($SecretsB + @('FDDP_NS20_TS_ADMIN_PASSWORD', 'FDDP_NS20_MINIO_ROOT_PASSWORD', 'FDDP_NS20_REDIS_PASSWORD'))
  Confirm-Plan @(
    "docker compose -p $ProjB -f work\compose-base\docker-compose.yml -f compose\ns20-isolated.override.yml up -d --wait postgres kafka",
    "docker compose -p $ProjB ... up -d mailpit   (waits for the runner's certificate)",
    "docker create/start $RunnerName (run-b) on $ProjB`_default with volume $ProjB`_mailpit-tls; answer its stop/start kafka requests (NS-83)",
    "afterwards: results\runs\$(Split-Path $script:RunDir -Leaf)\run-b and docker compose -p $ProjB down -v"
  )
  $r = Invoke-WithComposeEnv { Invoke-Docker -Arguments ((Get-ComposeArgs $ProjB) + @('up', '-d', '--wait', '--wait-timeout', '300', 'postgres', 'kafka')) -Stream }
  if ($r.Code -ne 0) { Remove-Project $ProjB; Stop-Launcher "docker compose up failed (exit $($r.Code))" }
  Test-StackHealthy $ProjB @('postgres', 'kafka')
  $pre = @(Get-KafkaTopics | Where-Object { @('alerts.triggered', 'notifications.dispatch') -contains $_ })
  if ($pre.Count) { Remove-Project $ProjB; Stop-Launcher "the broker is not fresh (has: $($pre -join ', '))" }
  $r = Invoke-WithComposeEnv { Invoke-Docker -Arguments ((Get-ComposeArgs $ProjB) + @('up', '-d', 'mailpit')) -Stream }
  $mp = Get-ContainerInfo 'fddp-mailpit'
  if ($r.Code -ne 0 -or -not $mp -or $mp.Project -ne $ProjB) { Remove-Project $ProjB; Stop-Launcher 'fddp-mailpit was not created in fddp-ns20' }
  try {
    $script:RcB = Invoke-Runner 'run-b' $ProjB @('postgres', 'kafka', 'mailpit') $SecretsB $src
    $ml = Invoke-Docker -Arguments @('logs', 'fddp-mailpit') -NoLog
    Set-Content -LiteralPath ([System.IO.Path]::Combine($script:RunDir, 'run-b', 'mailpit-container.log')) -Encoding UTF8 -Value (Protect-Text $ml.Text)
  } finally { Remove-Project $ProjB; Write-Ok "$ProjB removed (down -v)" }
  foreach ($f in @('summary.md', 'summary.json')) {
    $p = [System.IO.Path]::Combine($script:RunDir, 'run-b', 'container-out', $f)
    if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination (Join-Path $script:RunDir $(if ($f -eq 'summary.md') { 'SUMMARY.md' } else { 'summary.json' })) -Force }
  }
  Write-Info "Run B runner exit code: $($script:RcB) (0 = NS-86 PASS; 1 = FAIL; 2 = NOT RUN)"
}

function Save-RunRecord {
  if (-not $script:RunDir) { return }
  $hits = 0
  Get-ChildItem -LiteralPath $script:RunDir -Recurse -File | ForEach-Object {
    $text = $null
    try { $text = [System.IO.File]::ReadAllText($_.FullName) } catch { return }
    $safe = Protect-Text $text
    if ($safe -ne $text) { $hits++; [System.IO.File]::WriteAllText($_.FullName, $safe) }
  }
  $record = @(
    'Task 20 real-infrastructure run record',
    "Started by run-task20-verification.ps1 -Step $Step$(if ($IncludeAE79) { ' -IncludeAE79' })",
    "Finished (UTC): $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))",
    "Computer: $env:COMPUTERNAME  PowerShell: $($PSVersionTable.PSVersion)",
    "Run A runner exit code: $(if ($null -eq $script:RcA) { 'not run' } else { $script:RcA })   Run B runner exit code: $(if ($null -eq $script:RcB) { 'not run' } else { $script:RcB })",
    "Host-side password re-check: $hits file(s) needed redaction", '',
    'Commands executed by the launcher (password values are never on a command line; -e passes names only):'
  ) + ($script:CommandLog | ForEach-Object { "  $(Protect-Text $_)" })
  Set-Content -LiteralPath (Join-Path $script:RunDir 'run-record.txt') -Encoding UTF8 -Value $record
}

function Show-Result {
  Write-Section 'Result'
  $sumJson = Join-Path $script:RunDir 'summary.json'
  if (Test-Path -LiteralPath $sumJson) {
    $sum = Get-Content -LiteralPath $sumJson -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($g in @('NS-86', 'NS-81', 'NS-82', 'NS-83', 'NS-84', 'NS-85', 'AE-55', 'AE-79')) {
      $r = $sum.results.$g
      $color = switch ($r.status) { 'PASS' { 'Green' } 'FAIL' { 'Red' } default { 'Yellow' } }
      Write-Host ("  {0}  {1,-8} {2}" -f $g, $r.status, $r.evidence) -ForegroundColor $color
    }
    Write-Host ''; Write-Host "  Overall: $($sum.overall)"
  } else { Write-Bad 'no summary.json: the run did not complete; every criterion is NOT RUN. See console.log.' }
  Write-Host "  Results folder: $script:RunDir"
  Write-Host '  Next: fill in results\RESULTS_TEMPLATE.md from SUMMARY.md and send the sanitized folder to the owner.'
}

function Invoke-Status {
  Write-Section 'Status'
  foreach ($svc in $Services.Keys) { $c = Get-ContainerInfo $Services[$svc].Container; if ($c) { Write-Info ("{0,-18} project={1} status={2} health={3}" -f $c.Name, $c.Project, $c.Status, $c.Health) } }
  $rn = Get-ContainerInfo $RunnerName; if ($rn) { Write-Info "$RunnerName status=$($rn.Status)" }
  foreach ($p in @($ProjA, $ProjB)) { Write-Info "$p volumes: $((Get-ProjectObjects 'volume' $p) -join ', ')" }
  $img = Invoke-Docker -Arguments @('image', 'inspect', '--format', '{{.Id}}', $RunnerImage) -NoLog
  Write-Info "runner image: $(if ($img.Code -eq 0) { $RunnerImage } else { '(not built)' })"
  if (Test-Path -LiteralPath $RunsDir) { $last = Get-ChildItem -LiteralPath $RunsDir -Directory | Sort-Object Name | Select-Object -Last 1; if ($last) { Write-Info "last run: results\runs\$($last.Name)" } }
}

function Invoke-Down {
  Write-Section "Down: remove ONLY what this package created ($ProjA, $ProjB, $RunnerName)"
  if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Stop-Launcher 'docker is not on PATH' }
  Confirm-Plan @("docker rm -f $RunnerName (only if it carries the label $RunnerLabel)",
    "docker compose -p $ProjA ... down -v --remove-orphans", "docker compose -p $ProjB ... down -v --remove-orphans",
    'keeps: every other container, volume, network and image')
  Remove-Runner
  Remove-Project $ProjA; Remove-Project $ProjB
  Write-Ok 'removed'
}

function Invoke-Clean {
  Invoke-Down
  Confirm-Plan @("docker image rm $RunnerImage", 'remove work\')
  if ((Invoke-Docker -Arguments @('image', 'inspect', $RunnerImage) -NoLog).Code -eq 0) { [void](Invoke-Docker -Arguments @('image', 'rm', $RunnerImage)) }
  if (Test-Path -LiteralPath $WorkDir) { Remove-Item -LiteralPath $WorkDir -Recurse -Force }
  Write-Ok 'runner image and work\ removed (results\ kept)'
}

Write-Host 'FDDP Task 20 real-infrastructure verification launcher' -ForegroundColor White
Write-Host 'Status until NS-86 passes: "Task 20 implemented; pending external verification".'
Write-Host 'Use a DISPOSABLE machine only. Never a shared or production broker, database or mail server.'
New-Item -ItemType Directory -Force -Path $WorkDir, $RunsDir | Out-Null
$exit = 0
$script:Completed = $false
try {
  switch ($Step) {
    'Preflight' { Invoke-Preflight }
    'Build' { Invoke-Build }
    'RunA' { Invoke-RunA; Save-RunRecord; $exit = $script:RcA }
    'RunB' { Invoke-RunB; Save-RunRecord; Show-Result; $exit = $script:RcB }
    'All' { Invoke-Preflight; Invoke-Build; Invoke-RunA; Invoke-RunB; Save-RunRecord; Show-Result; $exit = $script:RcB }
    'Status' { Invoke-Status }
    'Down' { Invoke-Down }
    'Clean' { Invoke-Clean }
  }
  $script:Completed = $true
} catch {
  Write-Host ''
  Write-Host "  $($_.Exception.Message)" -ForegroundColor Red
  if ($script:RunDir) { try { Save-RunRecord } catch { } }
  $exit = 3
} finally {
  if (-not $script:Completed) {
    # Stopped by an error or Ctrl+C: say plainly what may remain and how to remove it (own projects only).
    try {
      $left = @()
      foreach ($p in @($ProjA, $ProjB)) { if ((Get-ProjectObjects 'volume' $p).Count -or (Get-ProjectObjects 'network' $p).Count) { $left += $p } }
      if (Get-ContainerInfo $RunnerName) { $left += $RunnerName }
      if ($left.Count) { Write-Warn "the launcher did not finish; these resources of this package may remain: $($left -join ', ')"; Write-Info 'remove them with: .\run-task20-verification.ps1 -Step Down   (nothing else is touched)' }
    } catch { Write-Info 'if a run was interrupted, run: .\run-task20-verification.ps1 -Step Down' }
    if ($script:RunDir) { Write-Info "partial results (if any): $script:RunDir" }
  }
  Clear-Secrets
}
if ($null -eq $exit) { $exit = 2 }
Write-Host ''
Write-Host "Launcher finished with code $exit (0 = NS-86 PASS; 1 = a FAIL; 2 = NOT RUN; 3 = stopped before or during setup)."
if ($script:PreviousOutputEncoding) { try { [Console]::OutputEncoding = $script:PreviousOutputEncoding } catch { } }
exit ([int]$exit)
