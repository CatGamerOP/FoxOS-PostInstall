@echo off
title Install FoxOS Post-Install
:: Copies this folder to C:\Program Files\FoxOS Post-Install, adds a "FoxOS Post-Install" shortcut to the Desktop
:: and opens it. Asks for administrator rights. For a FoxOS image folder: Install.ps1 -ImageRoot "D:\FoxOS\Image"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install.ps1" %*
