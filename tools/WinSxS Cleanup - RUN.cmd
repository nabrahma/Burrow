@echo off
REM Elevates and really performs the WinSxS component store + Windows Update cache
REM cleanup. Burrow itself does NOT do this - it is a separate, slower DISM job.
REM
REM DEFAULT: runs WITHOUT /ResetBase, so you keep the ability to uninstall Windows
REM updates and roll back a bad one. For maximum space at the cost of losing that
REM permanently, delete ',-KeepUpdateRollback' from the line below.
title WinSxS Cleanup - ADMIN
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
 "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','\"%~dp0WinSxS-Cleanup.ps1\"','-KeepUpdateRollback'"
