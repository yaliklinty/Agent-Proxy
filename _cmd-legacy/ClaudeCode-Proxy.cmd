@echo off
setlocal
set "script=%~dp0launch-claude-code.ps1"
if not exist "%script%" set "script=%~dp0..\launch-claude-code.ps1"
if not exist "%script%" (
    echo Missing launcher script: "%script%"
    pause
    exit /b 2
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%script%" %*
set "rc=%ERRORLEVEL%"
if not "%rc%"=="0" (
    pause
    exit /b %rc%
)
exit /b 0
