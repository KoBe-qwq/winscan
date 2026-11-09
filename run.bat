@echo off
setlocal EnableExtensions
title WinScan - Hardware and Software Inventory
chcp 65001 >nul 2>&1

set "SCRIPT_DIR=%~dp0"
if "%SCRIPT_DIR:~-1%"=="\" set "SCRIPT_DIR=%SCRIPT_DIR:~0,-1%"

rem ---- Locate a 64-bit Windows PowerShell (important: 32-bit host misses 64-bit registry) ----
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" (
    set "PS_EXE=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
)

if not exist "%PS_EXE%" (
    echo.
    echo [ERROR] Windows PowerShell was not found.
    echo         Expected at: %PS_EXE%
    echo.
    pause
    exit /b 2
)

if not exist "%SCRIPT_DIR%\collector.ps1" (
    echo.
    echo [ERROR] collector.ps1 is missing. Keep run.bat and collector.ps1 in the same folder.
    echo.
    pause
    exit /b 2
)

"%PS_EXE%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%\collector.ps1" %*
set "RC=%ERRORLEVEL%"

rem Non-zero means the script failed to start or hit a fatal error; keep the window open.
if not "%RC%"=="0" (
    echo.
    echo [WinScan] exited with code %RC%.
    pause
)

exit /b %RC%
