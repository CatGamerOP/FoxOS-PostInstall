@echo off
title FoxOS Post-Install
:: PostInstall.ps1 asks for administrator rights itself (and keeps any arguments, e.g. -DryRun).
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0PostInstall.ps1" %*
