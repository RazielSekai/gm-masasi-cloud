@echo off
setlocal
cd /d "%~dp0"

where node >nul 2>nul
if not errorlevel 1 (
  node "%~dp0serve-efe-test.cjs"
  goto :end
)

where py >nul 2>nul
if not errorlevel 1 (
  echo Node.js bulunamadi. Python yerel sunucusu kullaniliyor.
  start "" "http://127.0.0.1:8000/"
  py -m http.server 8000 --bind 127.0.0.1
  goto :end
)

where python >nul 2>nul
if not errorlevel 1 (
  echo Node.js bulunamadi. Python yerel sunucusu kullaniliyor.
  start "" "http://127.0.0.1:8000/"
  python -m http.server 8000 --bind 127.0.0.1
  goto :end
)

echo Node.js veya Python bulunamadi.
echo Bunlardan biri kurulu olmadan mevcut GM Masasi HTML'i localhost uzerinden acilamaz.
pause

:end
echo.
echo GM Masasi yerel sunucusu durdu.
pause
