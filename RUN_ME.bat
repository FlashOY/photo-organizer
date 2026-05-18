@echo off
chcp 65001 >nul
title Organize Photos

echo.
echo  ╔══════════════════════════════════════╗
echo  ║     ORGANIZE PHOTOS — ЗАПУСК         ║
echo  ╚══════════════════════════════════════╝
echo.

:: Проверяем наличие PowerShell
where powershell >nul 2>&1
if %errorlevel% neq 0 (
    echo  [ОШИБКА] PowerShell не найден!
    pause
    exit /b 1
)

echo  Запуск Organize-Photos.ps1 ...
echo  Если появится запрос политики выполнения — введите: R
echo.

:: Запускаем PowerShell-скрипт из той же папки что и этот .bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Organize-Photos.ps1"

if %errorlevel% neq 0 (
    echo.
    echo  [ОШИБКА] Скрипт завершился с ошибкой. Код: %errorlevel%
    pause
)
