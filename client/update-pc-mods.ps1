<#
.SYNOPSIS
    Brings an already-working Graham family instance up to date with the server's mods.

.DESCRIPTION
    Use this when the game disconnects with "Channel of mod ... is missing on the
    client side, but required on the server!" -- that means the server gained mods
    and this PC's instance has not caught up.

    Unlike setup-pc.ps1, this does NOT import anything: importing creates a SECOND
    instance and leaves the stale one sitting there to be launched by mistake. This
    updates the mods folder of the instance that already exists.

    The mod list comes from the pack the mini serves on :8123, so this script never
    needs editing when mods change -- rebuild the pack on the mini and re-run it.
    Most mods are downloaded from Modrinth; the ones we build ourselves (wishwell)
    ride along inside the pack and are copied straight out of it.

    It always asks the mini for the pack first. A .mrpack sitting on this PC is
    used only when you ask for one (-PackPath / -UseLocalPack) or when the mini
    cannot be reached -- a file on disk is easily older than the server, and
    updating from a stale one looks exactly like success while the game keeps
    kicking you.

    Safe to re-run: a downloaded jar already present is left alone, and a bundled
    jar is rewritten only when its contents changed. The one thing it deletes is
    an older copy of a mod we build ourselves, because NeoForge refuses to start
    with two builds of the same mod. Any other unexpected jar is only reported.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File update-pc-mods.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File update-pc-mods.ps1 -UseLocalPack
    Mini off and not coming back on tonight: use the graham-family.mrpack copied
    next to this script (from the USB stick), old as it may be.
#>
[CmdletBinding()]
param(
    # A .mrpack on this PC to use INSTEAD of asking the mini. Rarely right.
    [string]$PackPath = '',
    # Same, for the graham-family.mrpack sitting next to this script.
    [switch]$UseLocalPack,
    # Tried in order otherwise (the mini serves client/ on 8123).
    [string[]]$PackUrls = @(
        'http://homeserver.local:8123/graham-family.mrpack',
        'http://192.0.2.238:8123/graham-family.mrpack'
    )
)

$ErrorActionPreference = 'Stop'
# PS 5.1's per-buffer progress bar slows Invoke-WebRequest by 10-50x, and these
# are Create-sized jars on a 120s clock -- the bar alone can run them out of time.
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

function Write-Step { param($m) Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Ok   { param($m) Write-Host "    $m" -ForegroundColor Green }
function Write-Warn { param($m) Write-Host "    $m" -ForegroundColor Yellow }

# SHA1 of a zip entry's contents, read straight out of the pack -- nothing is
# unpacked to disk just to compare it.
function Get-EntrySha1 {
    param($Entry)
    $stream = $Entry.Open()
    try { return (Get-FileHash -InputStream $stream -Algorithm SHA1).Hash.ToLower() }
    finally { $stream.Dispose() }
}

# 'wishwell-0.1.0.jar' -> 'wishwell': the file name with a trailing -<version>
# cut off, so two builds of the same mod compare equal. A version with a dash in
# it simply won't match, which just means we report instead of delete.
function Get-JarStem {
    param([string]$Name)
    $stem = $Name -replace '\.jar$', ''
    return ($stem -replace '-\d[^-]*$', '')
}

# True when a jar is there but is not the length the pack says it should be --
# a download that never finished. Older versions of this script wrote straight
# to the final name, so half-jars from a timed-out run are already out on the
# PCs, and a jar that exists is otherwise never looked at again.
function Test-Truncated {
    param([string]$Path, [long]$Size)
    if ($Size -le 0) { return $false }          # pack lists no size for this one
    $f = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    return ($f -and $f.Length -ne $Size)
}

# When a file on disk is used instead of the mini, say how old it is.
function Get-MadeOn {
    param([string]$Path)
    try { return (Get-Item -LiteralPath $Path).LastWriteTime.ToString('d MMM yyyy') }
    catch { return 'date unknown' }
}

# ------------------------------------------------------------------- pack ---
Write-Step 'Getting the current pack'

# The mini is asked first, always. The README launches this script out of %TEMP%,
# which is also where the download lands, so "the pack next to this script" is
# last week's download -- and believing it is how a player gets told "already up
# to date" while the server goes on kicking them. Disk is opt-in or last resort.
$adjacent = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'graham-family.mrpack' } else { '' }
if ($UseLocalPack -and -not $PackPath) {
    if (-not $adjacent) {
        # $PSScriptRoot is empty when the script is piped in rather than run as a file.
        Write-Warn '-UseLocalPack means "the pack sitting next to this script", and this script'
        Write-Warn 'is not running from a folder. Name the file instead:'
        Write-Warn '  -PackPath C:\path\to\graham-family.mrpack'
        exit 1
    }
    $PackPath = $adjacent
}

if ($PackPath) {
    if (-not (Test-Path -LiteralPath $PackPath)) {
        Write-Warn "There is no pack file at $PackPath"
        Write-Warn 'Run this again without -PackPath / -UseLocalPack and it will fetch the'
        Write-Warn 'current one from the mini.'
        exit 1
    }
    # .NET resolves a relative path against a different current directory than
    # PowerShell does, and the zip below is opened by .NET.
    $PackPath = (Resolve-Path -LiteralPath $PackPath).Path
    Write-Warn 'NOT asking the mini -- using the pack file you pointed at:'
    Write-Warn "  $PackPath (made $(Get-MadeOn $PackPath))"
    Write-Warn 'It only knows the mods that existed the day it was made.'
} else {
    # Deliberately NOT 'graham-family.mrpack': that is the name a copied client
    # folder uses, and a download must never be mistakable for one of those.
    $PackPath = Join-Path $env:TEMP 'graham-family-from-mini.mrpack'
    $part = "$PackPath.part"
    $got = $false
    foreach ($url in $PackUrls) {
        try {
            # Downloading straight to the final name is how a timed-out transfer
            # leaves half a pack behind; land it on .part, move it only whole.
            Invoke-WebRequest -Uri $url -OutFile $part -UseBasicParsing -TimeoutSec 20
            Move-Item -LiteralPath $part -Destination $PackPath -Force
            Write-Ok "downloaded from $url"
            $got = $true
            break
        } catch {
            Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
            Write-Warn "no answer from $url"
        }
    }
    if (-not $got -and $adjacent -and (Test-Path -LiteralPath $adjacent)) {
        $PackPath = (Resolve-Path -LiteralPath $adjacent).Path
        Write-Warn '*** COULD NOT REACH THE MINI ***'
        Write-Warn "Falling back to the pack file next to this script, made $(Get-MadeOn $PackPath)."
        Write-Warn 'That is a guess at what the server wants, not the answer. If the game still'
        Write-Warn 'says a mod is missing, this file is too old -- turn the mini on, get this PC'
        Write-Warn 'on the home Wi-Fi, and run this again.'
        $got = $true
    }
    if (-not $got) {
        Write-Warn 'Could not reach the mini. It is probably off, asleep, or this PC is on'
        Write-Warn 'the wrong Wi-Fi. Start the mini and run this again.'
        exit 1
    }
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$wanted = @()
$zip = $null
# The pack has to stay open all the way through the update, because the mods it
# bundles are extracted from it down there. So everything runs inside one try
# whose finally owns the dispose, and the parsing keeps its own catch.
try {
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($PackPath)
        $entry = $zip.Entries | Where-Object { $_.FullName -eq 'modrinth.index.json' }
        if (-not $entry) { throw 'no modrinth.index.json inside' }
        $reader = New-Object IO.StreamReader($entry.Open())
        try { $index = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
        foreach ($f in $index.files) {
            $wanted += [pscustomobject]@{
                # index paths are 'mods/x.jar' with a forward slash, so cut it by hand
                # rather than trusting Split-Path with a non-Windows separator
                Name  = ($f.path -replace '^.*/', '')
                Url   = $f.downloads[0]
                Sha1  = $f.hashes.sha1
                Size  = $f.fileSize
                Entry = $null
            }
        }
        # Mods we build ourselves have no Modrinth version to download, so the pack
        # carries the jar in overrides/mods and files[] never mentions it. They are
        # wanted like any other mod -- otherwise the report at the bottom would tell
        # the player to delete the one mod only we ship.
        foreach ($over in $zip.Entries) {
            # a pack may use overrides/ or client-overrides/; take the jars sitting
            # directly in mods/ under either one
            if ($over.FullName -match '^(client-)?overrides/mods/[^/]+\.jar$') {
                $wanted += [pscustomobject]@{
                    Name  = ($over.FullName -replace '^.*/', '')
                    Url   = $null
                    Sha1  = $null
                    Size  = 0
                    Entry = $over
                }
            }
        }
    } catch {
        Write-Warn "That pack file is damaged or not a real .mrpack ($($_.Exception.Message))."
        Write-Warn "Delete $PackPath and run this again."
        exit 1
    }
    $bundled = @($wanted | Where-Object { $_.Entry }).Count
    # Print the pack's own version number: it is the only way to tell from the
    # output whether this run read the current pack or an old copy. It is what
    # build-mrpack.py printed on the mini -- PACK_VERSION, plus a short hash of
    # the jars we build ourselves when there are any.
    $packVersion = if ($index.versionId) { $index.versionId } else { 'unnumbered' }
    Write-Ok "pack version $packVersion"
    Write-Ok "pack lists $($wanted.Count) mods"
    if ($bundled -gt 0) { Write-Ok "$bundled of them come bundled inside the pack" }

    # ---------------------------------------------------------- instances ---
    Write-Step 'Finding the family instance'

    # Same rule setup-pc.ps1 uses: the app names the folder after the pack, and our
    # instances are the ones carrying our Create jar. Unrelated instances are never touched.
    $targets = @()
    foreach ($root in @((Join-Path $env:APPDATA 'ModrinthApp'),
                        (Join-Path $env:APPDATA 'com.modrinth.theseus'))) {
        $profiles = Join-Path $root 'profiles'
        if (-not (Test-Path -LiteralPath $profiles)) { continue }
        $targets += @(Get-ChildItem -LiteralPath $profiles -Directory -ErrorAction SilentlyContinue |
            Where-Object {
                $mods = Join-Path $_.FullName 'mods'
                ($_.Name -like 'Graham Family*') -or
                ((Test-Path -LiteralPath $mods) -and
                 @(Get-ChildItem -LiteralPath $mods -Filter 'create-1.21.1-*.jar' -ErrorAction SilentlyContinue).Count -gt 0)
            } | ForEach-Object { $_.FullName })
    }

    if ($targets.Count -eq 0) {
        Write-Warn 'No family instance found on this PC. Nothing to update -- run setup.bat'
        Write-Warn '(or setup-pc.ps1) instead, which installs the pack from scratch.'
        exit 1
    }
    foreach ($t in $targets) { Write-Ok "instance: $t" }

    # -------------------------------------------------------------- mods ----
    Write-Step 'Updating mods'

    $added = 0
    $removed = 0
    $failed = 0
    foreach ($dir in $targets) {
        $mods = Join-Path $dir 'mods'
        if (-not (Test-Path -LiteralPath $mods)) { New-Item -ItemType Directory -Path $mods | Out-Null }

        # Bundled jars confirmed sitting in THIS instance, for the cleanup below.
        $bundledOk = @()
        foreach ($m in $wanted) {
            $dest = Join-Path $mods $m.Name
            try {
                if ($m.Entry) {
                    # A bundled jar is not pinned the way a download is: a rebuilt
                    # wishwell-0.1.0.jar keeps its name and changes its bytes, so the
                    # file merely being there proves nothing. Compare the contents and
                    # write only when they differ -- re-runs stay cheap, and a player
                    # who runs this after a rebuild actually gets the new jar.
                    $existed = Test-Path -LiteralPath $dest
                    $current = $existed -and
                               ((Get-FileHash -LiteralPath $dest -Algorithm SHA1).Hash.ToLower() -eq (Get-EntrySha1 $m.Entry))
                    if (-not $current) {
                        [IO.Compression.ZipFileExtensions]::ExtractToFile($m.Entry, $dest, $true)
                        if ($existed) { Write-Ok "replaced $($m.Name) (rebuilt since last time)" }
                        else          { Write-Ok "added $($m.Name)" }
                        $added++
                    }
                    $bundledOk += $m.Name
                } elseif ((-not (Test-Path -LiteralPath $dest)) -or (Test-Truncated -Path $dest -Size $m.Size)) {
                    # Downloads skip on the name alone: the index pins their sha1, so a
                    # jar with that name is always the same jar. Which is exactly why a
                    # half-downloaded one must never be left sitting at $dest -- every
                    # later run would skip it and NeoForge would choke on it at startup.
                    # So download beside it and move it into place only once it is whole
                    # and matches, the same way setup-pc.ps1 fetches the pack.
                    $broken = Test-Path -LiteralPath $dest    # only ever a short file here
                    $part = "$dest.part"
                    try {
                        Invoke-WebRequest -Uri $m.Url -OutFile $part -UseBasicParsing -TimeoutSec 120
                        $have = (Get-FileHash -LiteralPath $part -Algorithm SHA1).Hash.ToLower()
                        if ($have -ne $m.Sha1.ToLower()) { throw 'downloaded file did not match its checksum' }
                        Move-Item -LiteralPath $part -Destination $dest -Force
                    } catch {
                        Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
                        throw $_          # the catch below names the mod and counts it
                    }
                    if ($broken) { Write-Ok "downloaded $($m.Name) again (the copy here was incomplete)" }
                    else         { Write-Ok "added $($m.Name)" }
                    $added++
                }
            } catch {
                Write-Warn "could not add $($m.Name): $($_.Exception.Message)"
                $failed++
            }
        }

        $names = @($wanted | ForEach-Object { $_.Name })
        $extra = @(Get-ChildItem -LiteralPath $mods -Filter '*.jar' -ErrorAction SilentlyContinue |
                   Where-Object { $names -notcontains $_.Name } | ForEach-Object { $_.Name })

        # Our own bundled jars carry their version in the name, so wishwell 0.1.0 ->
        # 0.2.0 leaves the old jar sitting next to the new one -- and NeoForge refuses
        # to load two builds of the same mod, which reaches the player as the game not
        # starting at all. Deleting a superseded copy of a mod WE ship is safe (the
        # replacement is already in place, checked just above), so do it rather than
        # print a warning about it. Only these: anything else stays report-only.
        $ourStems = @($bundledOk | ForEach-Object { Get-JarStem $_ })
        $stale = @($extra | Where-Object { $ourStems -contains (Get-JarStem $_) })
        foreach ($old in $stale) {
            $new = @($bundledOk | Where-Object { (Get-JarStem $_) -eq (Get-JarStem $old) })[0]
            try {
                Remove-Item -LiteralPath (Join-Path $mods $old) -Force
                Write-Ok "removed the old $old -- $new replaces it"
                $removed++
            } catch {
                Write-Warn "could not delete the old $old -- delete this file by hand or the"
                Write-Warn "game will not start: $mods\$old"
                $failed++
            }
        }
        $extra = @($extra | Where-Object { $stale -notcontains $_ })

        # Report-only: a jar the pack does not list is usually a leftover from an older
        # pack version and can make the server refuse the connection too. Deleting is
        # the player's call, so this only names them.
        if ($extra.Count -gt 0) {
            Write-Warn "not in the pack (probably old versions -- delete them if the game still refuses to join):"
            foreach ($e in $extra) { Write-Warn "  $mods\$e" }
        }
    }
} finally {
    if ($zip) { $zip.Dispose() }
}

Write-Step 'Done'
if ($added -eq 0 -and $removed -eq 0 -and $failed -eq 0) {
    Write-Ok 'Already up to date -- every mod in the pack was already installed.'
} else {
    if ($added -gt 0)   { Write-Ok "$added mod(s) added or updated" }
    if ($removed -gt 0) { Write-Ok "$removed old mod file(s) removed" }
    if ($failed -gt 0)  { Write-Warn "$failed mod(s) failed -- re-run to retry them" }
}
Write-Host @"

------------------------------------------------------------------
Close the Modrinth App completely, reopen it, then Play the
"Graham Family" instance and join from Multiplayer.

Still says "missing on the client side"? Re-run this after deleting
any jars it listed as "not in the pack" above.
------------------------------------------------------------------
"@ -ForegroundColor White
