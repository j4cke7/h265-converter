@echo off
start "" conhost --headless powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0h265-gui.ps1"
