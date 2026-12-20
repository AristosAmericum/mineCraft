<#
.SYNOPSIS
    Sets up a Windows PC to play on the Graham family Minecraft server.

.DESCRIPTION
    Installs the Modrinth App, hands it graham-family.mrpack (Minecraft 1.21.1 +
    NeoForge 21.1.248, family server preloaded in the Multiplayer list), and
    repairs the server list of every instance that already exists -- the family
    entries are MERGED into servers.dat, existing servers are kept, and the
    original file is backed up once as servers.dat.bak. Safe to re-run: every
    step skips itself when already done, and any step that fails (no internet,
    mini asleep) is reported in plain language while the rest still runs.

    The vanilla launcher (26.x) CANNOT join this server -- Minecraft has no
    cross-version compatibility. This creates a separate 1.21.1 instance and
    only adds the server entries to the vanilla launcher's list.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File setup-pc.ps1
#>
[CmdletBinding()]
param(
    # The .mrpack. Defaults to one sitting next to this script; resolved below,
    # because $PSScriptRoot is empty when the script is piped in over SSH.
    [string]$PackPath = '',
    # Tried in order when no local pack is found (the mini serves client/ on 8123).
    [string[]]$PackUrls = @(
        'http://homeserver.local:8123/graham-family.mrpack',
        'http://192.0.2.238:8123/graham-family.mrpack'
    ),
    # mDNS name survives DHCP changes; the plain IP is the fallback entry.
    [string]$ServerHost = 'homeserver.local',
    [string]$ServerIp = '192.0.2.238',
    [int]$ServerPort = 25565
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# PS 5.1's per-buffer progress bar slows Invoke-WebRequest by 10-50x.
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (-not $PackPath) {
    $base = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
    $PackPath = Join-Path $base 'graham-family.mrpack'
}
# GUI apps launched from an SSH session don't surface on the physical desktop,
# so the import has to be clicked on the PC itself.
$IsRemote = [bool]($env:SSH_CLIENT -or $env:SSH_CONNECTION -or $env:SSH_TTY)

function Write-Step { param($m) Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Ok   { param($m) Write-Host "    OK  $m" -ForegroundColor Green }
function Write-Warn { param($m) Write-Host "    !   $m" -ForegroundColor Yellow }

function Get-ModrinthInstall {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $found = Get-ItemProperty $keys -ErrorAction SilentlyContinue |
             Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -like '*Modrinth*' } |
             Select-Object -First 1
    if ($found) { return $found.DisplayName }
    $exe = Join-Path $env:LOCALAPPDATA 'Programs\Modrinth App\Modrinth App.exe'
    if (Test-Path -LiteralPath $exe) { return 'Modrinth App' }
    return $null
}

function Find-Winget {
    $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    # Over SSH the WindowsApps alias dir is often missing from PATH.
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $alias) { return $alias }
    return $null
}

function Install-FromGitHub {
    Write-Warn 'winget unavailable -- falling back to the GitHub release.'
    $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/modrinth/code/releases/latest' `
                             -Headers @{ 'User-Agent' = 'graham-mc-setup' } -UseBasicParsing
    $asset = $rel.assets | Where-Object { $_.name -like '*x64-setup.exe' } | Select-Object -First 1
    if (-not $asset) { throw 'No x64 installer in the latest Modrinth release.' }

    $dest = Join-Path $env:TEMP $asset.name
    Write-Host "    downloading $($asset.name) ($([math]::Round($asset.size/1MB,1)) MB)"
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $dest -UseBasicParsing
    Write-Host '    running installer (silent)'
    # Tauri ships an NSIS installer; /S is its silent switch.
    $p = Start-Process -FilePath $dest -ArgumentList '/S' -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Installer exited with code $($p.ExitCode)." }
}

# --- servers.dat --------------------------------------------------------------
# Uncompressed NBT matching what ServerList.save() writes:
# root compound { servers: list of compound { name, ip, ... } }, big-endian.

function Get-NbtString {
    param([string]$Text)
    $raw = [Text.Encoding]::UTF8.GetBytes($Text)
    $len = [byte[]]@((($raw.Length -shr 8) -band 0xFF), ($raw.Length -band 0xFF))
    return [byte[]]($len + $raw)
}

function Get-ServerEntryBytes {
    param([string]$Name, [string]$Address)
    $b  = [byte[]]@(0x08) + (Get-NbtString 'name') + (Get-NbtString $Name)
    $b += [byte[]]@(0x08) + (Get-NbtString 'ip')   + (Get-NbtString $Address)
    $b += [byte[]]@(0x00)                          # TAG_End of the entry
    return [byte[]]$b
}

function New-ServersDatBytes {
    param([object[]]$EntryBlocks)   # raw bytes of each entry compound
    $count = [byte[]][BitConverter]::GetBytes([int]$EntryBlocks.Count)
    [Array]::Reverse($count)        # NBT is big-endian
    $body = [byte[]]@()
    foreach ($e in $EntryBlocks) { $body += [byte[]]$e }
    $servers = [byte[]]@(0x09) + (Get-NbtString 'servers') + [byte[]]@(0x0A) + $count + $body
    return [byte[]]([byte[]]@(0x0A) + (Get-NbtString '') + $servers + [byte[]]@(0x00))
}

function Read-ServerEntries {
    # Parses an uncompressed servers.dat into @{ Raw; Ip } per entry, keeping
    # each entry's raw bytes so unknown tags (icon, acceptTextures) survive a
    # rebuild untouched. Throws on anything unexpected -- the caller then falls
    # back to replacing the file (with a backup).
    param([byte[]]$Data)
    $st = @{ p = 0 }
    function ReadBytes([int]$n) {
        if ($n -eq 0) { return ,([byte[]]@()) }
        if ($n -lt 0 -or $st.p + $n -gt $Data.Length) { throw 'truncated servers.dat' }
        $r = [byte[]]$Data[$st.p..($st.p + $n - 1)]
        $st.p += $n
        return ,$r
    }
    function ReadU16 { $b = ReadBytes 2; return ([int]$b[0] * 256 + [int]$b[1]) }
    function ReadI32 {
        $b = ReadBytes 4
        return (([int]$b[0] -shl 24) -bor ([int]$b[1] -shl 16) -bor ([int]$b[2] -shl 8) -bor [int]$b[3])
    }
    function ReadStr {
        $n = ReadU16
        if ($n -eq 0) { return '' }
        return [Text.Encoding]::UTF8.GetString((ReadBytes $n))
    }
    function SkipPayload([int]$type) {
        switch ($type) {
            1 { [void](ReadBytes 1) }
            2 { [void](ReadBytes 2) }
            3 { [void](ReadBytes 4) }
            4 { [void](ReadBytes 8) }
            5 { [void](ReadBytes 4) }
            6 { [void](ReadBytes 8) }
            7 { $n = ReadI32; [void](ReadBytes $n) }
            8 { $n = ReadU16; [void](ReadBytes $n) }
            11 { $n = ReadI32; [void](ReadBytes (4 * $n)) }
            12 { $n = ReadI32; [void](ReadBytes (8 * $n)) }
            default { throw "unsupported NBT tag $type in server entry" }
        }
    }

    if ((ReadBytes 1)[0] -ne 0x0A) { throw 'no root compound' }
    if ((ReadStr) -ne '') { throw 'root compound is named' }
    if ((ReadBytes 1)[0] -ne 0x09) { throw 'first tag is not the servers list' }
    if ((ReadStr) -ne 'servers') { throw 'first tag is not named servers' }
    $elemType = [int](ReadBytes 1)[0]
    $count = ReadI32
    if ($count -lt 0 -or $count -gt 1000) { throw 'implausible server count' }
    if ($count -gt 0 -and $elemType -ne 0x0A) { throw 'servers list is not of compounds' }
    $entries = @()
    for ($i = 0; $i -lt $count; $i++) {
        $start = $st.p
        $ip = ''
        while ($true) {
            $t = [int](ReadBytes 1)[0]
            if ($t -eq 0) { break }
            $tagName = ReadStr
            if ($t -eq 8 -and $tagName -eq 'ip') { $ip = ReadStr }
            else { SkipPayload $t }
        }
        $entries += ,@{ Raw = [byte[]]$Data[$start..($st.p - 1)]; Ip = $ip }
    }
    if ((ReadBytes 1)[0] -ne 0x00) { throw 'root compound not closed' }
    if ($st.p -ne $Data.Length) { throw 'trailing bytes after root' }
    # No unary comma: the caller wraps this call in @(), which would nest a
    # comma-preserved array (PS collects a command's single array output as one
    # element). Plain return + @() yields the flat entry array for 0/1/N.
    return $entries
}

function Repair-ServerList {
    # Merges the family entries into servers.dat of every game dir that plays
    # (or will play) on this server. Existing entries are preserved; the
    # original file is backed up ONCE as servers.dat.bak and never clobbered.
    param([object[]]$FamilyEntries)   # each: @{ Name; Ip }
    $familyBlocks = @($FamilyEntries | ForEach-Object { ,(Get-ServerEntryBytes -Name $_.Name -Address $_.Ip) })
    # Compare addresses with the default-port suffix stripped, so 'host' and
    # 'host:25565' (the pack bakes the former, users may type either) dedup.
    $familyIps = @($FamilyEntries | ForEach-Object { $_.Ip -replace ':25565$', '' })

    $targets = @()
    $skipped = @()
    # Modrinth App instances (both data-dir names the app has used). Family
    # instances are matched by pack name (the app names the folder after the
    # pack) or by our pack's Create jar; unrelated instances are never touched.
    foreach ($root in @((Join-Path $env:APPDATA 'ModrinthApp'),
                        (Join-Path $env:APPDATA 'com.modrinth.theseus'))) {
        $profiles = Join-Path $root 'profiles'
        if (-not (Test-Path -LiteralPath $profiles)) { continue }
        $dirs = @(Get-ChildItem -LiteralPath $profiles -Directory -ErrorAction SilentlyContinue)
        $ours = @($dirs | Where-Object {
            $mods = Join-Path $_.FullName 'mods'
            ($_.Name -like 'Graham Family*') -or
            ((Test-Path -LiteralPath $mods) -and
             @(Get-ChildItem -LiteralPath $mods -Filter 'create-1.21.1-*.jar' -ErrorAction SilentlyContinue).Count -gt 0)
        })
        $targets += @($ours | ForEach-Object { $_.FullName })
        $skipped += @($dirs | Where-Object { $ours -notcontains $_ } | ForEach-Object { $_.Name })
    }

    # Vanilla launcher too: it can't JOIN a modded server, but merging the
    # entries in (without losing any existing ones) beats a mysteriously
    # absent server.
    $vanilla = Join-Path $env:APPDATA '.minecraft'
    if (Test-Path -LiteralPath $vanilla) { $targets += $vanilla }

    $patched = @()
    foreach ($dir in $targets) {
        try {
            $dat = Join-Path $dir 'servers.dat'
            $keepBlocks = @()
            if (Test-Path -LiteralPath $dat) {
                $existing = [IO.File]::ReadAllBytes($dat)
                $entries = $null
                try { $entries = @(Read-ServerEntries -Data $existing) } catch { }
                if ($null -ne $entries) {
                    $have = @($entries | ForEach-Object { $_.Ip -replace ':25565$', '' })
                    if (@($familyIps | Where-Object { $have -notcontains $_ }).Count -eq 0) {
                        $patched += "$dir (already set up)"
                        continue
                    }
                    $keepBlocks = @($entries | Where-Object { $familyIps -notcontains ($_.Ip -replace ':25565$', '') } |
                                    ForEach-Object { ,$_.Raw })
                } else {
                    Write-Warn "couldn't read the server list in $dir -- replacing it (original kept as servers.dat.bak)"
                }
                if (-not (Test-Path -LiteralPath "$dat.bak")) { [IO.File]::Copy($dat, "$dat.bak") }
            }
            [IO.File]::WriteAllBytes($dat, (New-ServersDatBytes -EntryBlocks (@($keepBlocks) + $familyBlocks)))
            $patched += $dir
        } catch {
            Write-Warn "couldn't update $dir : $($_.Exception.Message)"
        }
    }
    if ($skipped.Count -gt 0) {
        Write-Host "    (other instances left untouched: $($skipped -join ', '))"
    }
    return ,$patched
}

function Test-Tcp {
    param([string]$TargetHost, [int]$Port)
    try {
        $c = New-Object Net.Sockets.TcpClient
        try {
            $ar = $c.BeginConnect($TargetHost, $Port, $null, $null)
            return [bool]($ar.AsyncWaitHandle.WaitOne(3000) -and $c.Connected)
        } finally { $c.Close() }
    } catch { return $false }
}

try {

# ---------------------------------------------------------------- launcher ---
Write-Step 'Checking for the Modrinth App'
$appReady = $false
$installed = Get-ModrinthInstall
if ($installed) {
    Write-Ok "already installed ($installed)"
    $appReady = $true
} else {
    $winget = Find-Winget
    if ($winget) {
        Write-Host '    installing via winget (a few minutes is normal)'
        # PS 7 can turn native stderr into a terminating error, and winget is
        # chatty, so never let the attempt itself abort the run.
        try {
            & $winget install -e --id Modrinth.ModrinthApp `
                --accept-package-agreements --accept-source-agreements --silent
        } catch {
            Write-Warn "winget failed: $($_.Exception.Message)"
        }
    }
    # winget returns non-zero for "already installed" too, so re-check rather
    # than trusting exit codes; same for the GitHub fallback.
    if (-not (Get-ModrinthInstall)) {
        try { Install-FromGitHub }
        catch { Write-Warn "automatic install failed: $($_.Exception.Message)" }
    }
    if (Get-ModrinthInstall) {
        Write-Ok 'Modrinth App installed'
        $appReady = $true
    } else {
        Write-Warn 'Could not install the Modrinth App automatically.'
        Write-Warn 'Install it yourself from https://modrinth.com/app, then run setup.bat'
        Write-Warn 'again -- it picks up where it left off. The other steps continue now.'
    }
}

# -------------------------------------------------------------------- pack ---
Write-Step 'Locating the modpack'
# Desktop via the known-folder API: honors OneDrive folder redirection.
$desktop = [Environment]::GetFolderPath('Desktop')
if (-not $desktop -or -not (Test-Path -LiteralPath $desktop)) { $desktop = $env:TEMP }
$downloadedPack = Join-Path $desktop 'graham-family.mrpack'
if (-not (Test-Path -LiteralPath $PackPath) -and (Test-Path -LiteralPath $downloadedPack)) {
    $PackPath = $downloadedPack     # an earlier run already downloaded it
}
if (-not (Test-Path -LiteralPath $PackPath)) {
    $got = $false
    $tmp = "$downloadedPack.part"
    foreach ($url in $PackUrls) {
        Write-Host "    trying $url"
        try {
            Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing -TimeoutSec 15
            Move-Item -LiteralPath $tmp -Destination $downloadedPack -Force
            $got = $true; break
        } catch {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            Write-Warn "download failed: $($_.Exception.Message)"
        }
    }
    if ($got) {
        $PackPath = $downloadedPack
    } else {
        Write-Warn 'could not get graham-family.mrpack: none next to this script and the'
        Write-Warn 'mini is unreachable. The server-list fix below still runs; for a fresh'
        Write-Warn 'install, copy the whole client folder from the USB stick and run its setup.bat.'
        $PackPath = $null
    }
}

# A truncated or wrong-typed download fails confusingly inside the launcher,
# so confirm it really is an mrpack before handing it over.
$hasServers = $false
if ($PackPath) {
    $PackPath = (Resolve-Path -LiteralPath $PackPath).Path
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = $null
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($PackPath)
        if (-not ($zip.Entries | Where-Object { $_.FullName -eq 'modrinth.index.json' })) {
            throw 'no modrinth.index.json inside'
        }
        $hasServers = [bool]($zip.Entries | Where-Object { $_.FullName -eq 'overrides/servers.dat' })
        Write-Ok "pack OK: $PackPath"
        if ($hasServers) { Write-Ok 'server is preloaded in the pack' }
    } catch {
        Write-Warn "$PackPath is damaged or not a real .mrpack (likely a truncated or"
        Write-Warn 'failed download). Delete that file and run setup.bat again.'
        Write-Warn 'The other steps continue now.'
        $PackPath = $null
    } finally {
        if ($zip) { $zip.Dispose() }
    }
}

# ---------------------------------------------------- existing instances -----
Write-Step 'Adding the family server to existing game installs'
# Portless when on Minecraft's default port, byte-matching what the pack bakes
# into overrides/servers.dat -- so pack-created instances dedup as already set up.
$portSuffix = if ($ServerPort -eq 25565) { '' } else { ":$ServerPort" }
$serverEntries = @(
    @{ Name = 'Graham Family';             Ip = "${ServerHost}${portSuffix}" },
    @{ Name = 'Graham Family (backup IP)'; Ip = "${ServerIp}${portSuffix}" }
)
$patched = Repair-ServerList -FamilyEntries $serverEntries
if ($patched.Count -gt 0) {
    foreach ($p in $patched) { Write-Ok "server list updated: $p" }
} else {
    Write-Ok 'no existing installs found -- the imported pack brings its own list'
}

# ------------------------------------------------------------------ server ---
Write-Step "Testing the server (${ServerHost} / ${ServerIp} port ${ServerPort})"
$nameOk = Test-Tcp -TargetHost $ServerHost -Port $ServerPort
$ipOk   = if ($nameOk) { $true } else { Test-Tcp -TargetHost $ServerIp -Port $ServerPort }
if ($nameOk) {
    Write-Ok "server reachable at ${ServerHost}:${ServerPort} -- use the 'Graham Family' entry"
} elseif ($ipOk) {
    Write-Ok "server reachable at ${ServerIp}:${ServerPort}"
    Write-Warn "the name $ServerHost didn't resolve on this PC -- use the 'Graham Family (backup IP)' entry"
} else {
    Write-Warn 'cannot reach the server on either address. Most likely one of:'
    Write-Warn '  - the Mac mini is off or asleep -- check it'
    Write-Warn '  - this PC is on the wrong Wi-Fi (guest network?) -- join the main home Wi-Fi'
    Write-Warn 'This does not block setup; the server entries are installed either way.'
}

# ------------------------------------------------------------------ import ---
Write-Step 'Opening the pack in the Modrinth App'
if (-not $PackPath) {
    Write-Warn 'skipped -- no usable pack file this run (see above).'
} elseif (-not $appReady) {
    Write-Warn "skipped -- once the Modrinth App is installed, import $PackPath"
} elseif ($IsRemote) {
    Write-Warn 'running over SSH -- skipping the GUI step.'
    Write-Warn 'Everything else is done; import the pack on the PC itself.'
} else {
    try {
        Start-Process -FilePath $PackPath
        Write-Ok 'import dialog requested'
    } catch {
        Write-Warn "couldn't auto-open: $($_.Exception.Message)"
    }
}

if ($PackPath -and $appReady) {
    Write-Host @"

------------------------------------------------------------------
Finish in the Modrinth App window:

  1. Confirm the import if it prompts (otherwise: + > Import from file
     > $PackPath).
  2. Sign in with the Microsoft account that owns Java Edition.
  3. Play the "Graham Family" instance -- first launch downloads
     NeoForge and the mods, so give it a few minutes.
  4. Multiplayer > "Graham Family" -- or "Graham Family (backup IP)"
     if the first shows as unreachable > Join.

Do NOT use the vanilla launcher (26.x) -- it cannot join a 1.21.1 server.
------------------------------------------------------------------
"@ -ForegroundColor White
} else {
    Write-Host @"

------------------------------------------------------------------
Setup is partly done -- fix the warning above, then run setup.bat
again. It is safe to re-run as many times as needed.
------------------------------------------------------------------
"@ -ForegroundColor White
}

} catch {
    Write-Host "`n==> SETUP STOPPED: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
