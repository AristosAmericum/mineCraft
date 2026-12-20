# Graham family Minecraft -- diagnostic for Kid's laptop.
# Read-only except one probe: it starts the Modrinth App to see if it stays up.
# Sends the report to the Mac mini over Tailscale; also prints it on screen.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$r = New-Object System.Collections.Generic.List[string]
function Add-Line($s) { $r.Add([string]$s); Write-Host $s }

Add-Line "=== diag $(Get-Date) ==="
Add-Line "user: $env:USERNAME  machine: $env:COMPUTERNAME"
$os = Get-CimInstance Win32_OperatingSystem
Add-Line "os: $($os.Caption) build $($os.BuildNumber)"

# --- Modrinth install state ---
$exe = Join-Path $env:LOCALAPPDATA 'Programs\Modrinth App\Modrinth App.exe'
Add-Line "modrinth exe present: $(Test-Path $exe)  ($exe)"
$keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
          'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
          'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
Get-ItemProperty $keys -ErrorAction SilentlyContinue |
  Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -like '*Modrinth*' } |
  ForEach-Object { Add-Line "modrinth registry: $($_.DisplayName) $($_.DisplayVersion)" }

# --- WebView2 runtime (Modrinth needs it to draw its window) ---
$wvFound = $false
foreach ($k in @('HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
                 'HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
                 'HKCU:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}')) {
    $p = Get-ItemProperty $k -ErrorAction SilentlyContinue
    if ($p -and $p.PSObject.Properties['pv']) { Add-Line "webview2: pv=$($p.pv) ($k)"; $wvFound = $true }
}
if (-not $wvFound) { Add-Line 'webview2: NOT FOUND -- likely why the app shows nothing' }

# --- Modrinth data dirs, profiles, latest log ---
foreach ($root in @("$env:APPDATA\ModrinthApp", "$env:APPDATA\com.modrinth.theseus")) {
    Add-Line "datadir $root : $(Test-Path $root)"
    $prof = Join-Path $root 'profiles'
    if (Test-Path $prof) {
        Get-ChildItem $prof -Directory -ErrorAction SilentlyContinue |
          ForEach-Object { Add-Line "  instance: $($_.Name)" }
    }
    foreach ($logs in @((Join-Path $root 'logs'), (Join-Path $root 'launcher_logs'))) {
        if (Test-Path $logs) {
            $f = Get-ChildItem $logs -File -ErrorAction SilentlyContinue |
                 Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($f) {
                Add-Line "  latest app log: $($f.FullName) ($($f.LastWriteTime))"
                Get-Content $f.FullName -Tail 25 -ErrorAction SilentlyContinue |
                  ForEach-Object { Add-Line "    | $_" }
            }
        }
    }
}

# --- launch probe ---
if (Test-Path $exe) {
    $pre = @(Get-Process -Name 'Modrinth App' -ErrorAction SilentlyContinue)
    if ($pre.Count -gt 0) {
        Add-Line "modrinth already running: pid $($pre[0].Id) title='$($pre[0].MainWindowTitle)'"
    } else {
        Add-Line 'launch probe: starting Modrinth App, waiting 10s...'
        Start-Process $exe
        Start-Sleep -Seconds 10
        $post = @(Get-Process -Name 'Modrinth App' -ErrorAction SilentlyContinue)
        if ($post.Count -gt 0) {
            Add-Line "  still running: pid $($post[0].Id) title='$($post[0].MainWindowTitle)'"
        } else {
            Add-Line '  process GONE 10s after launch -- it is crashing at startup'
        }
    }
}

# --- recent crash events mentioning Modrinth/WebView ---
Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000,1026; StartTime=(Get-Date).AddDays(-2)} `
             -MaxEvents 30 -ErrorAction SilentlyContinue |
  Where-Object { $_.Message -match 'Modrinth|WebView|msedgewebview' } |
  ForEach-Object { Add-Line "crash event: $($_.TimeCreated)  $(($_.Message -split "`n")[0..2] -join ' / ')" }

Add-Line "vanilla servers.dat present: $(Test-Path "$env:APPDATA\.minecraft\servers.dat")"

# --- send home ---
$body = ($r -join "`n")
try {
    Invoke-RestMethod -Method Post -Uri 'http://100.64.0.1:8124/' -Body $body -TimeoutSec 20 | Out-Null
    Write-Host "`nReport sent to the mini. You can close this window." -ForegroundColor Green
} catch {
    Write-Host "`nCould not send the report: $($_.Exception.Message)" -ForegroundColor Yellow
    Write-Host 'Take a photo of this window / copy the text back instead.'
}
