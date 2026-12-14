@echo off
rem Astron Sim - start everything (double-click). Settings are at the top of
rem console\start_astron.ps1 (USB-C screen position: console\show_screens.bat).
start "" /min powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0console\start_astron.ps1"
