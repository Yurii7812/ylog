@echo off
rem ylog の MCP サーバー（Windows）。使い方は bin/ylog-mcp と同じ。
setlocal
for %%I in ("%~dp0..") do set "ROOT=%%~fI"
set "NVIM_VERSION=v0.12.7"
set "NV=%ORDOCH_NVIM%"
if "%NV%"=="" set "NV=%LOCALAPPDATA%\ordoch\nvim\%NVIM_VERSION%\bin\nvim.exe"
if not exist "%NV%" (
  echo ylog-mcp: Neovim ^(%NVIM_VERSION%^) が見つかりません: %NV% 1>&2
  exit /b 1
)
set "NVIM_APPNAME=ordoch"
set "ORDOCH_ROOT=%ROOT%"
"%NV%" --headless -l "%ROOT%\lua\ordoch\mcp_server.lua" %*
