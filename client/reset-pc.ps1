# Graham family Minecraft -- full reset of a broken Modrinth install, then clean setup.
#
# RUN THIS IN KID'S OWN login session (his Administrator PowerShell), NOT over SSH:
# Minecraft installs per-Windows-user and the Microsoft sign-in window must open
# on his screen. Safe to re-run.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$r = New-Object System.Collections.Generic.List[string]
function L($s) { $r.Add([string]$s); Write-Host $s }
L "=== reset $(Get-Date)  user=$env:USERNAME ==="

# --- 1. stop the app ---
Get-Process 'Modrinth App' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep 2

# --- 2. run its uninstaller (silent) ---
$keys = @('HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
          'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
          'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
$m = Get-ItemProperty $keys -ErrorAction SilentlyContinue |
     Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -like '*Modrinth*' } |
     Select-Object -First 1
if ($m -and $m.PSObject.Properties['UninstallString'] -and $m.UninstallString) {
    L "uninstalling: $($m.DisplayName)"
    try {
        if ($m.UninstallString -match '^"?(.+?\.exe)"?\s*(.*)$') {
            $exe = $Matches[1]; $arg = $Matches[2]
            if ($arg -notmatch '/S') { $arg = "$arg /S" }
            Start-Process -FilePath $exe -ArgumentList $arg -Wait -ErrorAction Stop
        }
    } catch { L "uninstaller note: $($_.Exception.Message)" }
} else { L 'no Modrinth uninstall entry -- skipping to data purge' }

# --- 3. purge leftover data + program folders (this user only) ---
foreach ($d in @("$env:APPDATA\ModrinthApp",
                 "$env:LOCALAPPDATA\Programs\Modrinth App",
                 "$env:LOCALAPPDATA\com.modrinth.theseus")) {
    if (Test-Path -LiteralPath $d) {
        try { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction Stop; L "removed $d" }
        catch { L "could not remove $d : $($_.Exception.Message)" }
    }
}
Get-ChildItem -LiteralPath $env:APPDATA -Directory -Filter 'ModrinthApp.bak-*' -ErrorAction SilentlyContinue |
    ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue; L "removed $($_.Name)" }

# --- 4. GPU-safe WebView2 (stops the 0xc0000409 crash on launch) ---
[Environment]::SetEnvironmentVariable('WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS', '--disable-gpu', 'User')
$env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = '--disable-gpu'
L 'set WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=--disable-gpu'

# --- 5. hand off to the reviewed clean setup (fresh install + pack import + server list) ---
# Run as a separate process so its exit code can't abort this script's final report.
L 'running the clean setup (installs Modrinth fresh, imports the pack)...'
try {
    $s = "$env:TEMP\setup-pc.ps1"
    Invoke-WebRequest -Uri 'http://100.64.0.1:8123/setup-pc.ps1' -OutFile $s -UseBasicParsing -TimeoutSec 20
    Start-Process -FilePath 'powershell.exe' `
        -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',$s `
        -NoNewWindow -Wait
    L 'setup step finished (see its messages above)'
} catch { L "setup step failed: $($_.Exception.Message)" }

# --- 6. report home ---
$body = ($r -join "`n")
try { Invoke-RestMethod -Method Post -Uri 'http://100.64.0.1:8124/' -Body $body -TimeoutSec 20 | Out-Null
      Write-Host "`nReset report sent. Finish signing in in the Modrinth window." -ForegroundColor Green }
catch { Write-Host "`nCouldn't send report: $($_.Exception.Message). Copy the text above back instead." -ForegroundColor Yellow }
