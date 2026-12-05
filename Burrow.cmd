@echo off
REM Burrow - disk cleaner. Double-click to run as your normal user.
REM System caches (Windows temp, Windows Update, driver store) show greyed out;
REM use "Burrow (Admin).cmd" if you want those too.
start "" powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0src\Burrow.ps1"
