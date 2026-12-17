# ylog

*Ordo ab Chao* — 書くことに集中できる、ターミナルの構造化ジャーナリングアプリ。

## インストール

Neovim やアイコン用のフォントなど、必要なものはすべて一緒に入ります（管理者権限は要りません。普段の Neovim・設定には混ざりません）。入れ終わると、デスクトップに「ylog」のショートカットができます。

**Linux / macOS**（Intel・Apple Silicon）— ターミナルに貼り付けて Enter：

```sh
curl -fsSL https://raw.githubusercontent.com/Yurii7812/ylog/main/install.sh | sh
```

**Windows 10 / 11** — PowerShell に貼り付けて Enter：

```powershell
irm https://raw.githubusercontent.com/Yurii7812/ylog/main/install.ps1 | iex
```

初めて起動するとチュートリアルが始まります。

## 更新

ylog を閉じてから、ターミナル（Windows は PowerShell かコマンドプロンプト）で実行：

```sh
ylog --update
```

以前のバージョンでこのコマンドが未対応の場合は、上のインストールコマンドを一度実行してください。既存のノートはそのまま残ります。

## 使い方

```sh
ylog
```

初めて起動するとチュートリアルが始まります。設定は `gh`、操作の一覧は `?` です。
