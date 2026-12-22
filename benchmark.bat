@echo off
chcp 65001 >nul
cd /d "%~dp0"
python python\benchmark_db.py
if errorlevel 1 (
  echo.
  echo Ошибка выполнения. Проверьте сообщение выше.
  pause
  exit /b 1
)
echo.
echo Готово.
pause
