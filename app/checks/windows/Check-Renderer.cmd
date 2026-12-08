@echo off
rem Double-click: the renderer checks only, on both GPUs (about 2 minutes).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Run-Checks.ps1" -Renderer
