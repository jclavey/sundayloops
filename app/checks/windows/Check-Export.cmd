@echo off
rem Double-click: milestone S phase 3's export checks only, on both GPUs (about 40 minutes).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Run-Checks.ps1" -Export
