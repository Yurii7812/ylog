@echo off
rem ylog を起動する（Windows）。普段の Neovim とその設定・プラグインとは混ざらない専用の環境で動かす。
setlocal
for %%I in ("%~dp0..") do set "ROOT=%%~fI"
if /i "%~1"=="--update" (
  powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/Yurii7812/ylog/main/install.ps1 | iex"
  exit /b %ERRORLEVEL%
)
set "NVIM_VERSION=v0.12.7"
set "NV=%ORDOCH_NVIM%"
if "%NV%"=="" set "NV=%LOCALAPPDATA%\ordoch\nvim\%NVIM_VERSION%\bin\nvim.exe"
if not exist "%NV%" (
  echo ylog: Neovim ^(%NVIM_VERSION%^) が見つかりません: %NV%
  echo インストールをやり直してください。
  exit /b 1
)
set "NVIM_APPNAME=ordoch"
set "ORDOCH_ROOT=%ROOT%"
"%NV%" -u "%ROOT%\init.lua" %*
