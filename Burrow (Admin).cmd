@echo off
REM Burrow with Administrator rights - unlocks Windows temp, Windows Update cache,
REM Delivery Optimization, superseded drivers and the Logitech G HUB cache.
REM You will get a UAC prompt.
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
 "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File','\"%~dp0src\Burrow.ps1\"'"
