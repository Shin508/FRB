@echo off
setlocal
cd /d "%~dp0" || exit /b 1
title FRB - Portale di Amministrazione
if not exist "node_modules\.bin\vite.cmd" (
  echo Installa Node.js 24 e poi esegui npm.cmd ci in questa cartella.
  goto errore
)
if not exist "dist\index.html" (
  call npm.cmd run build
  if errorlevel 1 goto errore
)
echo Apertura del portale nel browser. Lascia aperta questa finestra durante l'uso.
echo Per arrestare l'anteprima premi Ctrl+C.
call npm.cmd run preview -- --open
if not errorlevel 1 exit /b 0
:errore
echo Controlla le istruzioni nel file README.md.
pause
exit /b 1
