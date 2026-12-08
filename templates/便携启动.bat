@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist "%~dp0ZZZModManager.ps1" (
  echo [错误] 未找到 ZZZModManager.ps1，请保持程序文件在同一目录。
  pause
  exit /b 1
)
if not exist "%~dp0绝区零MOD管理器.exe" (
  echo [提示] 未找到启动器，直接通过 PowerShell 运行...
  powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0ZZZModManager.ps1"
  exit /b 0
)
start "" "%~dp0绝区零MOD管理器.exe"
