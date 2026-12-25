@echo off
title FoxOS Post-Install
:: An update replaces this file while it runs, see "Updates" in README.md.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0PostInstall.ps1" %* & exit /b
