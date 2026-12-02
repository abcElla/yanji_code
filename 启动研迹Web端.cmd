@echo off
chcp 65001 >nul
title 启动研迹 Web 端
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\start-yanji-web.ps1"
if errorlevel 1 pause
