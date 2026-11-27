@echo off
rem Double-cliquez ici pour jouer. Le jeu se met a jour tout seul avant de demarrer.
chcp 65001 >nul
cd /d "%~dp0"
title Mornant - lancement

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0maj.ps1"

rem --- trouver Godot (dans ce dossier, sinon dans Telechargements) ---
set "GODOT="
for /r "%~dp0godot" %%f in (Godot*_win64.exe) do if not defined GODOT echo %%f | findstr /i /v console >nul && set "GODOT=%%f"
if not defined GODOT for /r "%USERPROFILE%\Downloads" %%f in (Godot_v4*_win64.exe) do if not defined GODOT echo %%f | findstr /i /v console >nul && set "GODOT=%%f"
if not defined GODOT (
  echo Godot est introuvable. Placez le dossier de Godot 4 dans "%~dp0godot" puis relancez.
  pause
  exit /b 1
)

rem --- preparer les nouveaux fichiers (rapide), puis lancer le jeu ---
echo Preparation des fichiers...
"%GODOT%" --headless --path "%~dp0game" --import >nul 2>&1
start "" "%GODOT%" --path "%~dp0game"
