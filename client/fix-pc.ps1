# Graham family Minecraft -- repair Modrinth App crash-on-launch (0xc0000409).
# Clears corrupt app state, forces a GPU-safe WebView2 mode, reinstalls clean,
# relaunches with a probe, and reports the result to the mini over Tailscale.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$r = New-Object System.Collections.Generic.List[string]
function Add-Line($s) { $r.Add([string]$s); Write-Host $s }
Add-Line "=== fix $(Get-Date) ==="

# --- 1. stop any running Modrinth ---
$procs = @(Get-Process -Name 'Modrinth App' -ErrorAction SilentlyContinue)
if ($procs.Count) { $procs | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 2; Add-Line "stopped $($procs.Count) Modrinth process(es)" }
else { Add-Line 'no Modrinth process running' }

# --- 2. back up (not delete) the corrupt app data so it rebuilds fresh ---
$data = Join-Path $env:APPDATA 'ModrinthApp'
if (Test-Path $data) {
    $bak = "$data.bak-$(Get-Date -Format yyyyMMdd-HHmmss)"
    try { Rename-Item -LiteralPath $data -NewName (Split-Path $bak -Leaf) -ErrorAction Stop; Add-Line "moved corrupt data -> $bak" }
    catch { Add-Line "could not move data dir: $($_.Exception.Message)" }
} else { Add-Line 'no app data dir to clear' }

# --- 3. force GPU-safe WebView2 (fixes most 0xc0000409 fail-fast crashes) ---
[Environment]::SetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', '--disable-gpu', 'User')
$env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = '--disable-gpu'
Add-Line 'set WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=--disable-gpu (user env)'

# --- 4. clean reinstall (winget --force, else GitHub release) ---
function Find-Exe {
    foreach ($p in @((Join-Path $env:LOCALAPPDATA 'Programs\Modrinth App\Modrinth App.exe'),
                     'C:\Program Files\Modrinth App\Modrinth App.exe',
                     (Join-Path $env:LOCALAPPDATA 'Modrinth App\Modrinth App.exe'))) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}
$winget = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
if (-not $winget) { $winget = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'; if (-not (Test-Path $winget)) { $winget = $null } }
if ($winget) {
    Add-Line 'reinstalling via winget --force (a few minutes)'
    try { & $winget install -e --id Modrinth.ModrinthApp --force --accept-package-agreements --accept-source-agreements --silent 2>&1 | Out-Null } catch { Add-Line "winget: $($_.Exception.Message)" }
}
if (-not (Find-Exe)) {
    Add-Line 'winget path did not land the exe -- trying the GitHub release'
    try {
        $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/modrinth/code/releases/latest' -Headers @{ 'User-Agent' = 'graham-mc-fix' } -UseBasicParsing
        $asset = $rel.assets | Where-Object { $_.name -like '*x64-setup.exe' } | Select-Object -First 1
        if ($asset) {
            $dl = Join-Path $env:TEMP $asset.name
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $dl -UseBasicParsing
            Start-Process -FilePath $dl -ArgumentList '/S' -Wait
            Add-Line "installed from GitHub: $($asset.name)"
        } else { Add-Line 'no x64 installer asset in latest release' }
    } catch { Add-Line "GitHub install failed: $($_.Exception.Message)" }
}
$exe = Find-Exe
Add-Line "exe after reinstall: $exe"

# --- 5. launch probe: does it now STAY up and open a window? ---
if ($exe) {
    Start-Process -FilePath $exe
    Start-Sleep -Seconds 15
    $post = @(Get-Process -Name 'Modrinth App' -ErrorAction SilentlyContinue)
    if ($post.Count) {
        $t = ($post | Where-Object { $_.MainWindowTitle } | Select-Object -First 1)
        Add-Line "RESULT: Modrinth is running (pid $($post[0].Id), window='$(if($t){$t.MainWindowTitle}else{'(loading)'})') -- FIXED"
    } else {
        Add-Line 'RESULT: still crashes after reinstall + gpu-safe -- needs the fallback (see note)'
    }
} else { Add-Line 'RESULT: could not install the app automatically' }

$body = ($r -join "`n")
try { Invoke-RestMethod -Method Post -Uri 'http://100.64.0.1:8124/' -Body $body -TimeoutSec 20 | Out-Null; Write-Host "`nReport sent. You can close this window." -ForegroundColor Green }
catch { Write-Host "`nCouldn't send report: $($_.Exception.Message). Copy the text above back instead." -ForegroundColor Yellow }
