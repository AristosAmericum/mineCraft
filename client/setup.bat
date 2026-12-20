@echo off
rem Graham Family Minecraft -- double-click setup for a Windows PC.
rem Runs the PowerShell script next to this file and keeps the window open
rem so any message can actually be read.
if not exist "%~dp0setup-pc.ps1" (
    echo.
    echo   Please EXTRACT the whole folder first: right-click the ZIP file,
    echo   choose "Extract All...", then run setup.bat from the EXTRACTED folder.
    echo.
    pause
    exit /b 1
)
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-pc.ps1"
echo.
echo (window stays open so you can read the messages above)
pause
