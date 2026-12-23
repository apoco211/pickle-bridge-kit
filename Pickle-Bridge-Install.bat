@echo off
chcp 65001 >nul
title BuilderStudioLab - Pickle PC Bridge Installer

echo.
echo  =====================================================
echo   BuilderStudioLab - Pickle PC Bridge Installer
echo   Starting setup wizard... Please wait a moment.
echo  =====================================================
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; irm 'https://raw.githubusercontent.com/apoco211/pickle-bridge-kit/main/setup.ps1' | iex } catch { Write-Host ''; Write-Host ('[ERROR] ' + $_.Exception.Message) -ForegroundColor Red; Write-Host ''; Read-Host 'Press Enter to close' }"

if errorlevel 1 (
    echo.
    echo [Notice] Setup exited with an error. Please capture this screen and share it.
    pause
)
