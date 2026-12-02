@echo off
chcp 65001 >nul
title 关闭研迹 Web 端
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\stop-yanji-web.ps1"
pause
