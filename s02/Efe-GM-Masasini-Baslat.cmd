@echo off
setlocal
cd /d "%~dp0"
where node >nul 2>nul
if errorlevel 1 (
  echo Node.js bulunamadi. GM Masasi mevcut uygulamasini calistirmak icin Node.js gerekir.
  pause
  exit /b 1
)
node "%~dp0serve-efe-test.cjs"
echo.
echo GM Masasi yerel sunucusu durdu.
pause
