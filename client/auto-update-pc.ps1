<#
.SYNOPSIS
    Keeps this PC's mods current by itself: the first logon of each day asks the
    mini whether the pack changed, and runs update-pc-mods.ps1 only when it did.

.DESCRIPTION
    Install once with -Install: registers a Scheduled Task ("Graham Family
    Minecraft Update") that runs this script hidden at every logon of the user
    who installed it. The script itself turns "every logon" into "once a day":
    the first logon of the day downloads the pack (a few KB) from the mini and
    reads its version number; every later logon that day exits without touching
    the network.

    A check that could not reach the mini does NOT count as the day's check --
    the PC may have logged on before the Wi-Fi came up, or the mini may be off
    -- so the next logon simply tries again. Only a check that got an answer
    writes the once-a-day stamp. Likewise an update that did not finish cleanly
    leaves the stamp unwritten and is retried at the next logon.

    When the version differs from the one recorded after the last successful
    update, the CURRENT update-pc-mods.ps1 is fetched from the mini and run --
    so the copy of this script sitting on the PC never goes stale: all the real
    update logic still comes from the mini every time.

    Everything it does is written to %LOCALAPPDATA%\graham-family\auto-update.log.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File auto-update-pc.ps1 -Install

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File auto-update-pc.ps1 -ForceCheck
    Ignore the once-a-day stamp and check right now (for testing the install).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File auto-update-pc.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    # Register the logon task (copies this script to %LOCALAPPDATA%\graham-family).
    [switch]$Install,
    # Remove the logon task.
    [switch]$Uninstall,
    # Ignore the daily stamp and check now.
    [switch]$ForceCheck,
    # Tried in order (the mini serves client/ on 8123).
    [string[]]$BaseUrls = @(
        'http://homeserver.local:8123',
        'http://192.0.2.238:8123'
    )
)

$ErrorActionPreference = 'Stop'
# PS 5.1's per-buffer progress bar slows Invoke-WebRequest by 10-50x.
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

$TaskName   = 'Graham Family Minecraft Update'
$DataDir    = Join-Path $env:LOCALAPPDATA 'graham-family'
$ScriptDest = Join-Path $DataDir 'auto-update-pc.ps1'
$StampFile  = Join-Path $DataDir 'last-check.txt'      # date of the last check that got an answer
$VersionFile = Join-Path $DataDir 'installed-pack-version.txt'
$LogFile    = Join-Path $DataDir 'auto-update.log'

function Write-Step { param($m) Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Ok   { param($m) Write-Host "    $m" -ForegroundColor Green }
function Write-Warn { param($m) Write-Host "    $m" -ForegroundColor Yellow }

New-Item -ItemType Directory -Force -Path $DataDir | Out-Null

# ---------------------------------------------------------------- install ---
if ($Uninstall) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-Ok "Removed the '$TaskName' task. The log and version files in"
    Write-Ok "$DataDir are left behind (harmless)."
    exit 0
}

if ($Install) {
    Write-Step 'Installing the logon update task'
    if (-not $PSCommandPath) {
        # Piped in (iwr | iex) there is no file to copy for the task to run later.
        Write-Warn 'This script must be run FROM A FILE to install itself. Download first:'
        Write-Warn '  iwr http://homeserver.local:8123/auto-update-pc.ps1 -OutFile "$env:TEMP\auto-update-pc.ps1"'
        Write-Warn '  powershell -ExecutionPolicy Bypass -File "$env:TEMP\auto-update-pc.ps1" -Install'
        exit 1
    }
    Copy-Item -LiteralPath $PSCommandPath -Destination $ScriptDest -Force

    $action  = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ScriptDest`""
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
    # Logon fires before Wi-Fi is up more often than not; give it a minute.
    $trigger.Delay = 'PT1M'
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable `
        -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
    try {
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
            -Settings $settings -Force | Out-Null
    } catch {
        Write-Warn "Could not register the task: $($_.Exception.Message)"
        Write-Warn 'Open PowerShell with "Run as administrator" and run the same command again.'
        exit 1
    }
    Write-Ok "Task '$TaskName' registered for $env:USERNAME -- runs hidden at every"
    Write-Ok 'logon; only the first logon each day actually asks the mini anything.'
    Write-Ok "Log: $LogFile"
    Write-Ok 'Test it now with:'
    Write-Ok "  powershell -ExecutionPolicy Bypass -File `"$ScriptDest`" -ForceCheck"
    exit 0
}

# ------------------------------------------------------------ daily check ---
# Runs hidden at EVERY logon; this stamp is what makes it once a day. Written
# only when the mini actually answered, so a logon that beat the Wi-Fi (or a
# day the mini is off) is retried at the next logon instead of being skipped.
function Write-Log {
    param($m)
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $m"
    Add-Content -LiteralPath $LogFile -Value $line
    Write-Host $line
}

$today = (Get-Date).ToString('yyyy-MM-dd')
if (-not $ForceCheck -and (Test-Path -LiteralPath $StampFile) -and
    (@(Get-Content -LiteralPath $StampFile -ErrorAction SilentlyContinue)[0] -eq $today)) {
    exit 0    # already checked today -- silent, this fires on every logon
}

# Keep the log from growing forever: at ~512KB keep the newest 300 lines.
$logInfo = Get-Item -LiteralPath $LogFile -ErrorAction SilentlyContinue
if ($logInfo -and $logInfo.Length -gt 512KB) {
    Set-Content -LiteralPath $LogFile -Value (Get-Content -LiteralPath $LogFile | Select-Object -Last 300)
}

# The pack is only a few KB, so downloading it IS the version query.
$packPath = Join-Path $env:TEMP 'graham-family-autocheck.mrpack'
$part = "$packPath.part"
$baseUrl = $null
foreach ($base in $BaseUrls) {
    try {
        Invoke-WebRequest -Uri "$base/graham-family.mrpack" -OutFile $part -UseBasicParsing -TimeoutSec 20
        Move-Item -LiteralPath $part -Destination $packPath -Force
        $baseUrl = $base
        break
    } catch {
        Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
    }
}
if (-not $baseUrl) {
    Write-Log 'could not reach the mini -- will try again at the next logon'
    exit 0
}

# Read versionId out of modrinth.index.json. build-mrpack.py folds a hash of
# the jars we build ourselves into it, so ANY change -- new mod, new pin, or
# just a rebuilt wishwell -- shows up as a different versionId.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$remote = $null
$zip = $null
try {
    $zip = [IO.Compression.ZipFile]::OpenRead($packPath)
    $entry = $zip.Entries | Where-Object { $_.FullName -eq 'modrinth.index.json' }
    if (-not $entry) { throw 'no modrinth.index.json inside' }
    $reader = New-Object IO.StreamReader($entry.Open())
    try { $remote = ($reader.ReadToEnd() | ConvertFrom-Json).versionId } finally { $reader.Dispose() }
} catch {
    Write-Log "downloaded pack unreadable ($($_.Exception.Message)) -- will try again at the next logon"
    exit 0
} finally {
    if ($zip) { $zip.Dispose() }
}
if (-not $remote) {
    Write-Log 'pack has no versionId -- will try again at the next logon'
    exit 0
}

$installed = ''
if (Test-Path -LiteralPath $VersionFile) {
    $installed = @(Get-Content -LiteralPath $VersionFile -ErrorAction SilentlyContinue)[0]
}

if ($installed -eq $remote) {
    Set-Content -LiteralPath $StampFile -Value $today
    Write-Log "pack $remote unchanged -- nothing to do"
    exit 0
}

$was = if ($installed) { $installed } else { 'unknown (first run)' }
Write-Log "pack changed: $was -> $remote -- running update-pc-mods.ps1"

# Always fetch the updater fresh from the mini: the update logic lives there,
# never in the copy of this script sitting on the PC.
$updater = Join-Path $env:TEMP 'update-pc-mods-auto.ps1'
try {
    Invoke-WebRequest -Uri "$baseUrl/update-pc-mods.ps1" -OutFile $updater -UseBasicParsing -TimeoutSec 20
} catch {
    Write-Log "could not fetch update-pc-mods.ps1 ($($_.Exception.Message)) -- will retry at the next logon"
    exit 0
}

# Child process: update-pc-mods.ps1 calls `exit` freely and must not take this
# script down with it.
$out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $updater 2>&1 | Out-String
$out -split "`r?`n" | Where-Object { $_ } | ForEach-Object { Add-Content -LiteralPath $LogFile -Value "    $_" }

# "mod(s) failed" reaches us with exit 0 (the updater only warns), so match the
# text too -- recording the new version then would skip the retry tomorrow.
if ($LASTEXITCODE -eq 0 -and $out -notmatch 'mod\(s\) failed') {
    Set-Content -LiteralPath $VersionFile -Value $remote
    Set-Content -LiteralPath $StampFile -Value $today
    Write-Log "updated to $remote"
} else {
    Write-Log "update did not finish cleanly (exit $LASTEXITCODE) -- will retry at the next logon"
}
