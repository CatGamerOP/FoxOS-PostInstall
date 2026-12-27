@echo off
title Add a FoxOS NVIDIA driver
:: Drag the driver (.exe) onto this file. FoxOS Post-Install only starts drivers whose SHA-256 is on its list.
if "%~1"=="" (echo Drag the driver's .exe onto this file.& pause& exit /b 1)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-KnownFiles.ps1" %*
pause
