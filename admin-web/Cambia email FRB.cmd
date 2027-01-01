@echo off
setlocal
cd /d "%~dp0"
node scripts/email.mjs
pause
