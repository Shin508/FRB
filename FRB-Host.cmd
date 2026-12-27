@echo off
setlocal
cd /d "%~dp0"
title FRB - Gestione del PC
python.exe -I -X utf8 "%~dp0scripts\windows_host.py" menu
if errorlevel 1 echo Configurazione interrotta. Puoi riaprire FRB-Host per riprovare.
pause
endlocal
