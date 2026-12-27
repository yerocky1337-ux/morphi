@echo off
REM ============================================================
REM install.bat — установка Нора на Windows
REM ============================================================
@echo off
chcp 65001 >nul

echo ╔══════════════════════════════════════════════════╗
echo ║       Установка Нора — Голосовой ассистент   ║
echo ╚══════════════════════════════════════════════════╝
echo.

cd /d "%~dp0"

REM 1. Проверка Python
echo. Проверка системы...
python --version >nul 2>&1
if %errorlevel% neq 0 (
    echo ❌ Python не найден. Установите Python 3.10+ с python.org
    pause
    exit /b 1
)
echo ✅ Python найден

REM 2. Создание venv
echo.
echo Создание виртуального окружения...
if not exist venv (
    python -m venv venv
    echo ✅ venv создан
) else (
    echo ⏺ venv уже существует
)

REM 3. Активация
call venv\Scripts\activate.bat
echo ✅ venv активирован

REM 4. Установка зависимостей
echo.
echo Установка зависимостей...
pip install --upgrade pip >nul 2>&1
pip install -r requirements.txt
echo ✅ Зависимости установлены

REM 5. Создание config
echo.
echo Настройка...
if not exist config.py (
    copy config.example.py config.py >nul
    echo ✅ config.py создан
) else (
    echo ⏺ config.py уже существует
)

REM 6. Создание ярлыка
echo.
echo Создание ярлыка на рабочем столе...
if exist "%USERPROFILE%\Desktop" (
    if not exist "%USERPROFILE%\Desktop\Nora.lnk" (
        powershell -Command "$WS = New-Object -ComObject WScript.Shell; $SC = $WS.CreateShortcut('%USERPROFILE%\Desktop\Nora.lnk'); $SC.TargetPath = '%~dp0venv\Scripts\python.exe'; $SC.Arguments = '%~dp0nora_app.py'; $SC.WorkingDirectory = '%~dp0'; $SC.Save()"
        echo ✅ Ярлык создан на рабочем столе
    )
)

echo.
echo ╔══════════════════════════════════════════════════╗
echo ║  ✅ Установка завершена!                        ║
echo ║                                                 ║
echo ║  Запуск:                                        ║
echo ║    python nora_app.py          — графический  ║
echo ║    python nora_app.py --cli    — консоль     ║
echo ║    python nora_app.py --server — серверный   ║
echo ║                                                 ║
echo ║  Веб-дашборд: http://localhost:8000             ║
echo ╚══════════════════════════════════════════════════╝

pause