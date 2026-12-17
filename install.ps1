# ylog のインストールと更新（Windows 10 / 11）。PowerShell で:
#   irm https://raw.githubusercontent.com/Yurii7812/ylog/main/install.ps1 | iex
#
# すること（管理者権限は要りません。普段の Neovim と設定には混ざりません）:
#   ・動作確認した版の Neovim を %LOCALAPPDATA%\ordoch\nvim\ に置く
#   ・ylog 本体を %LOCALAPPDATA%\ordoch\app\ に置く
#   ・アイコン用のフォント（Symbols Nerd Font）を、このユーザーのフォントとして入れる
#   ・ylog / ylog-mcp のコマンドを置き、PATH に足す
#   ・デスクトップとスタートメニューに「ylog」のショートカットを作る
# もう一度動かすと更新する。ノートには触らない。
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'

$NvimVersion = 'v0.12.7'
# 配布物の sha256（この版に固定。公式のリリースの digest）
$NvimSha = @{
  'nvim-win64.zip'     = 'c487a2c4fbbe633b62e2c981dbd775c1fd01e11312043d15ca613532565e54ab'
  'nvim-win-arm64.zip' = 'c39f908464ef7b6d9ab2afa8e65b649c336d28b68e9fbe2ffd37a522220fd629'
}
$Repo = 'Yurii7812/ylog'
$Branch = 'main'

function Say($m) { Write-Host $m }
function Die($m) { Write-Host "ylog: $m" -ForegroundColor Red; throw $m }

if ($env:OS -ne 'Windows_NT') { Die 'これは Windows 用です。Linux / macOS では install.sh を使ってください。' }

$base = Join-Path $env:LOCALAPPDATA 'ordoch'
$bin = Join-Path $base 'bin'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("ylog-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $base, $bin, $tmp | Out-Null

try {
  # 1. Neovim
  $nvimDir = Join-Path $base "nvim\$NvimVersion"
  if (Test-Path (Join-Path $nvimDir 'bin\nvim.exe')) {
    Say "Neovim $NvimVersion はもう入っています。"
  } else {
    Say "Neovim $NvimVersion を入れています…"
    $zipName = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'nvim-win-arm64.zip' } else { 'nvim-win64.zip' }
    $url = "https://github.com/neovim/neovim/releases/download/$NvimVersion"
    $zip = Join-Path $tmp $zipName
    Invoke-WebRequest -UseBasicParsing "$url/$zipName" -OutFile $zip
    $want = $NvimSha[$zipName]
    $got = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
    if (-not $want -or $got -ne $want.ToLower()) { Die 'Neovim のファイルが壊れています（sha256 が合いません）。' }
    $ex = Join-Path $tmp 'nvim'
    Expand-Archive -Path $zip -DestinationPath $ex -Force
    $inner = Get-ChildItem $ex -Directory | Select-Object -First 1
    New-Item -ItemType Directory -Force -Path (Join-Path $base 'nvim') | Out-Null
    if (Test-Path $nvimDir) { Remove-Item -Recurse -Force $nvimDir }
    Move-Item $inner.FullName $nvimDir
  }

  # 2. ylog 本体（ORDOCH_SRC があれば、そのフォルダから。試験用）
  Say 'ylog を入れています…'
  $app = Join-Path $base 'app'
  $new = Join-Path $tmp 'app'
  if ($env:ORDOCH_SRC) {
    Copy-Item -Recurse -Force $env:ORDOCH_SRC $new
  } else {
    $zip = Join-Path $tmp 'app.zip'
    Invoke-WebRequest -UseBasicParsing "https://codeload.github.com/$Repo/zip/refs/heads/$Branch" -OutFile $zip
    $ex = Join-Path $tmp 'appx'
    Expand-Archive -Path $zip -DestinationPath $ex -Force
    Move-Item (Get-ChildItem $ex -Directory | Select-Object -First 1).FullName $new
  }
  if (-not ((Test-Path (Join-Path $new 'init.lua')) -and (Test-Path (Join-Path $new 'bin\ylog.cmd')))) { Die 'ylog の取得に失敗しました。' }
  if (Test-Path $app) { Remove-Item -Recurse -Force $app }
  Move-Item $new $app

  # 3. アイコン用のフォント（このユーザーだけ。管理者権限は要らない）
  $fontDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
  if (Get-ChildItem $fontDir -Filter 'SymbolsNerdFont*.ttf' -ErrorAction SilentlyContinue) {
    Say 'アイコン用のフォントはもう入っています。'
  } else {
    Say 'アイコン用のフォントを入れています…'
    try {
      $fz = Join-Path $tmp 'sym.zip'
      Invoke-WebRequest -UseBasicParsing 'https://github.com/ryanoasis/nerd-fonts/releases/latest/download/NerdFontsSymbolsOnly.zip' -OutFile $fz
      $fx = Join-Path $tmp 'symx'
      Expand-Archive -Path $fz -DestinationPath $fx -Force
      New-Item -ItemType Directory -Force -Path $fontDir | Out-Null
      $reg = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
      Get-ChildItem $fx -Filter 'SymbolsNerdFont*.ttf' | ForEach-Object {
        Copy-Item $_.FullName $fontDir -Force
        New-ItemProperty -Path $reg -Name ($_.BaseName + ' (TrueType)') -Value (Join-Path $fontDir $_.Name) -PropertyType String -Force | Out-Null
      }
    } catch {
      Say '（フォントを入れられませんでした。アイコンが □ に見えるときは、Nerd Font を入れてください）'
    }
  }

  # 4. 起動コマンド
  # PATH に置く .cmd は、本体（app）の中のコマンドを呼ぶだけ（更新で本体を入れ替えても、そのまま使える）
  Set-Content -Path (Join-Path $bin 'ylog.cmd') -Encoding ASCII -Value "@echo off`r`ncall `"$app\bin\ylog.cmd`" %*"
  Set-Content -Path (Join-Path $bin 'ordoch.cmd') -Encoding ASCII -Value "@echo off`r`ncall `"$app\bin\ylog.cmd`" %*"
  Set-Content -Path (Join-Path $bin 'ylog-mcp.cmd') -Encoding ASCII -Value "@echo off`r`ncall `"$app\bin\ylog-mcp.cmd`" %*"

  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (($userPath -split ';') -notcontains $bin) {
    [Environment]::SetEnvironmentVariable('Path', ($userPath.TrimEnd(';') + ';' + $bin).TrimStart(';'), 'User')
    $pathAdded = $true
  }

  # 4b. 画像・アイコンがちゃんと出る端末（WezTerm）。入れられなくても ylog は使える
  $wezGui = $null
  if (-not $env:ORDOCH_NO_TERM) {
    $wezDir = Join-Path $base 'wezterm'
    $wezGui = Get-ChildItem $wezDir -Recurse -Filter 'wezterm-gui.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $wezGui) {
      Say '端末（WezTerm）を入れています…'
      try {
        $wu = 'https://github.com/wezterm/wezterm/releases/download/nightly'
        $wz = Join-Path $tmp 'wez.zip'
        Invoke-WebRequest -UseBasicParsing "$wu/WezTerm-windows-nightly.zip" -OutFile $wz
        $want = ((Invoke-WebRequest -UseBasicParsing "$wu/WezTerm-windows-nightly.zip.sha256").Content -split '\s+')[0]
        if ((Get-FileHash $wz -Algorithm SHA256).Hash -ne $want.ToUpper()) { throw 'sha256' }
        Expand-Archive -Path $wz -DestinationPath $wezDir -Force
        $wezGui = Get-ChildItem $wezDir -Recurse -Filter 'wezterm-gui.exe' | Select-Object -First 1
      } catch {
        Say '（WezTerm を入れられませんでした。いまの端末で ylog は使えます）'
      }
    }
  }

  # 5. ショートカット（デスクトップとスタートメニュー）
  $wt = Get-Command wt.exe -ErrorAction SilentlyContinue
  $sh = New-Object -ComObject WScript.Shell
  $targets = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))
  foreach ($dir in $targets) {
    if (-not $dir -or -not (Test-Path $dir)) { continue }
    $lnk = $sh.CreateShortcut((Join-Path $dir 'ylog.lnk'))
    if ($wezGui) {
      $lnk.TargetPath = $wezGui.FullName
      $lnk.Arguments = "start --cwd `"$env:USERPROFILE`" -- cmd /c `"$bin\ylog.cmd`""
    } elseif ($wt) {
      $lnk.TargetPath = $wt.Source
      $lnk.Arguments = "cmd /c `"$bin\ylog.cmd`""
    } else {
      $lnk.TargetPath = "$env:SystemRoot\System32\cmd.exe"
      $lnk.Arguments = "/c `"$bin\ylog.cmd`""
    }
    $lnk.IconLocation = "$app\assets\ylog.ico"
    $lnk.WorkingDirectory = $env:USERPROFILE
    $lnk.Description = 'ylog（構造化ジャーナリング）'
    $lnk.Save()
  }
} finally {
  Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
}

Say ''
Say 'できました。'
Say '  デスクトップの「ylog」を開くと始まります（ターミナルで ylog と打っても始まります）。'
if ($pathAdded) { Say '  ターミナルで使うときは、開き直してから ylog と打ってください。' }
Say '  初めての起動ではチュートリアルが始まります。'
