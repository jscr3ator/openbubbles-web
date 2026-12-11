@echo off
setlocal
cd /d "%~dp0" || goto failed
set "dockerOS="
for /f "delims=" %%A in ('docker info --format "{{.OSType}}" 2^>nul') do set "dockerOS=%%A"
if /i not "%dockerOS%"=="linux" (
  echo Start Docker Desktop in Linux containers mode, then open this file again.
  echo Download Docker Desktop at https://www.docker.com/products/docker-desktop/
  pause
  exit /b 1
)
echo Starting OpenBubbles Web. The first build can take several minutes.
docker compose up --build --detach --wait || goto failed
set "address="
for /f "delims=" %%A in ('docker compose port inbox 8741') do set "address=%%A"
if not defined address goto failed
echo Ready at http://%address%
start "" "http://%address%"
choice /c YN /m "Need to see your private server key?"
if not "%errorlevel%"=="1" goto done
echo Keep this key private. Anyone with it can access your messages.
docker compose exec -T inbox cat /data/access-key || goto failed
echo.
:done
echo For another device, open Settings in the inbox and select Connect another device.
echo You can close this window. Docker will keep the inbox running.
pause
exit /b 0
:failed
echo Startup failed. Check the error above. If port 8741 is busy, see docs\guide.md.
pause
exit /b 1
