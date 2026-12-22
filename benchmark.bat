@echo off
cd /d "%~dp0"

python python\benchmark_db.py

if errorlevel 1 (
    echo.
    echo Execution error. Check the message above.
    pause
    exit /b 1
)

echo.
echo Done.
pause
