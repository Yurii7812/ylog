# ylog

紙の日記と同じ考えで作った、チャット形式のジャーナリング（日記）アプリ。書くのはいつも「一番下に足す」だけ。大事なものは、あとで左のインデックス（ひとつだけ）に要点を書いて入れる。分類は、そのあとでトピックを付けるだけ。保存は全部ふつうの `.md` ファイル（日記は日付ごと、インデックスは `index.md`、あとで整理の印は `later.md`）。

## 入れ方 / Install

**Windows**: [Releases](https://github.com/Yurii7812/ylog/releases/latest) の `ylog-setup.exe` を開くだけ。
（署名していないので「Windows によって PC が保護されました」と出たら「詳細情報」→「実行」。 / The installer is unsigned: click “More info” → “Run anyway”.）

**macOS / Linux**: ターミナルで1行 / one line in a terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/Yurii7812/ylog/main/install.sh | sh
```

- macOS: `/Applications/ylog.app` に入る（Apple Silicon / Intel を自動で選ぶ）。
- Linux: `~/.local/share/ylog/ylog.AppImage` に入り、メニューと `ylog` コマンドから開ける。同じ行をもう一度流すと新しい版に上がる。

初めて開くと、言語（日本語 / English）と日記を置くフォルダを選ぶ。そのあと、本物の画面を触りながら使い方を覚える練習ができる。始める前に、練習で書いたものを残すかを選ぶ（残さない＝練習用の一時フォルダで、終わると消える／残す＝いまの日記でそのまま）。練習は「?」か ⚙ の設定からいつでも始められる。

⚙ の設定: 日記のフォルダを変える・前に使ったフォルダを開き直す・フォルダを開く・言語。

## 開発 / Development

```sh
git clone https://github.com/Yurii7812/ylog.git
cd ylog
npm install
npm start
```

環境変数 `YLOG_DIR` があれば、そのフォルダを使う。

- 試験: `npm test`（`src/store.js` の読み書き）
- 配る物を作る: `npm run dist`。`v*` のタグを push すると、GitHub Actions が Windows / macOS / Linux 用を作って Releases に置く。
- 言葉: `renderer/i18n.js`（日本語の文が鍵。英語の表と使い方の案内）
- 仕様: [docs/SPEC.md](docs/SPEC.md)

## キー

| キー | 動き |
|---|---|
| Enter / Shift+Enter | 送る / 改行 |
| Ctrl+K / Ctrl+L | 大区切り `---` / 小区切り `-` |
| Ctrl+I | 右の入力欄 ⇄ 左（インデックス）の入力欄 |
| Ctrl+P | パネルの開閉 |
| Ctrl+F | 検索 |
| Ctrl+M | 複数選択 |
| Ctrl+クリック | 吹き出し: 引用（続きを書く） |
| 項目のクリック | 指している吹き出しへ飛ぶ（もう一度で次のリンク） |
| 項目の Ctrl+クリック / Shift+クリック | 選ぶ（複数）/ 範囲 |
| 項目の ✎（右クリックの「編集」も同じ） | 中の文を直せる。編集中に吹き出しをクリックすると、その吹き出しへのリンクが足される（Ctrl+クリックは印を残す）。Enter・Esc・外をクリックで保存 |
| 右も絞る | トピックで絞っているとき、右の日記もその項目が指す吹き出しだけにする |
| 吹き出しのクリック（左に書いているとき・✎ のとき） | その吹き出しを項目に入れて、「あとで整理」の印を外す。Ctrl+クリックは印を残す。乗せると光る |
| Esc | ✎ をやめる → 選択を外す → 右も絞るを解く → トピックの絞り込みを解く → … |
| / | トピックの一覧（インデックスの入力欄が空のとき・項目を選んでいれば、その項目に付ける） |
| Esc | ✎ をやめる → 選択を外す → 右も絞るを解く → トピックの絞り込みを解く → … |

吹き出しに乗せると `☆`（あとで整理の印）、追加先があれば `←`（入れて印を外す）と `+`（入れるだけ）が出る。左の項目をクリックすると、その項目が追加先になる。

旧版のグループ（`YYYYMMDD-HHMMSS.md`）は、起動したときにインデックスへ移す（グループ名はトピックに。元のファイルは `old-groups/` に残る）。
