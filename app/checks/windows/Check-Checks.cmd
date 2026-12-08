@echo off
rem Double-click: milestone S phase 2's checks only (limits, brightness and flashing, loop and
rem motion against the Mac's figures, then Randomise timed), on both GPUs (about 10 minutes).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Run-Checks.ps1" -Checks
