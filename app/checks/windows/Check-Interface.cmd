@echo off
rem Double-click: milestone S phase 4's short checks (scripted editor drags on both GPUs, then
rem opening, importing and saving files), about 5 minutes. Then try the app by hand: README-interface.txt.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Run-Checks.ps1" -Interface
