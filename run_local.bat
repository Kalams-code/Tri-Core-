@echo off
setlocal
cd /d "%~dp0"

if /i "%~1"=="server" goto serve

set "PYTHON_CMD="
if exist ".venv\Scripts\python.exe" (
    set PYTHON_CMD="%CD%\.venv\Scripts\python.exe"
) else (
    where py >nul 2>nul
    if not errorlevel 1 (
        set "PYTHON_CMD=py -3"
    ) else (
        where python >nul 2>nul
        if not errorlevel 1 set "PYTHON_CMD=python"
    )
)

if not defined PYTHON_CMD (
    echo Python 3 is required. Install Python and the packages in backend\requirements.txt first.
    pause
    exit /b 1
)

call %PYTHON_CMD% -c "import sys, fastapi, uvicorn, pydantic, httpx; assert sys.version_info >= (3, 10)" >nul 2>nul
if errorlevel 1 (
    echo Python 3.10+ and the packages in backend\requirements.txt are required.
    echo Install the packages while online before using this launcher offline.
    pause
    exit /b 1
)

echo Starting the local Tri-Core frontend and backend...
echo Google sign-in and cloud sync are disabled in local mode. Drafts stay in each browser.
echo The server will print an address for you to enter in a browser.
set "LAN_IP="
for /f "delims=" %%I in ('powershell -NoProfile -Command "(Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' } | Select-Object -First 1 -ExpandProperty IPv4Address).IPAddress"') do if not defined LAN_IP set "LAN_IP=%%I"
if not defined LAN_IP set "LAN_IP=127.0.0.1"
set "TRI_CORE_PORT=8000"
powershell -NoProfile -Command "try { $r = Invoke-WebRequest -Uri 'http://%LAN_IP%:8000/api/health' -UseBasicParsing -TimeoutSec 1; if ($r.StatusCode -eq 200 -and $r.Content -match 'Tri-Core') { exit 0 } } catch {}; exit 1" >nul 2>nul
if not errorlevel 1 goto show_address

:find_port
netstat -ano | findstr /R /C:":%TRI_CORE_PORT% .*LISTENING" >nul
if errorlevel 1 goto start_server
set /a TRI_CORE_PORT+=1
if %TRI_CORE_PORT% GTR 8099 goto no_available_port
goto find_port

:start_server
echo Keep this server window open while using Tri-Core.
start "Tri-Core Local Python Server" /D "%CD%" cmd /k ""%~f0" server"
timeout /t 2 /nobreak >nul
goto show_address

:no_available_port
echo Could not find an available port between 8000 and 8099.
pause
exit /b 1

:show_address
echo.
echo Enter this address in your browser: http://%LAN_IP%:%TRI_CORE_PORT%/
echo On another device, make sure it is on the same Wi-Fi or local network.
echo Do not close this window or the Python server window while using Tri-Core.
echo.
pause
exit /b 0

:serve
set "TRI_CORE_OFFLINE_MODE=1"
call %PYTHON_CMD% -m uvicorn main:app --app-dir backend --host 0.0.0.0 --port %TRI_CORE_PORT%
endlocal
