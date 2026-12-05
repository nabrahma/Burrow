@echo off
REM Elevates, then runs the WinSxS / Windows Update cleanup in DRY RUN mode.
REM Measures and logs what WOULD be removed. Changes nothing.
title WinSxS Cleanup - DRY RUN
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
 "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','\"%~dp0WinSxS-Cleanup.ps1\"','-DryRun'"
