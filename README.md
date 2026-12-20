# ylog

紙の日記と同じ考えで作った、チャット形式のジャーナリング（日記）アプリ。書くのはいつも「一番下に足す」だけ。整理は、あとでグループに入れるだけ。保存は全部ふつうの `.md` ファイル。

## 動かす（Linux）

```sh
git clone https://github.com/Yurii7812/ylog.git
cd ylog
npm install
npm start
```

初回に、日記を置くフォルダを選ぶ。環境変数 `YLOG_DIR` があれば、そのフォルダを使う。

- 試験: `npm test`（`src/store.js` の読み書き）
- 仕様: [docs/SPEC.md](docs/SPEC.md)

## キー

| キー | 動き |
|---|---|
| Enter / Shift+Enter | 送る / 改行 |
| Ctrl+K / Ctrl+L | 大区切り `---` / 小区切り `-` |
| Ctrl+I | 入力欄へ |
| Ctrl+P | パネルの開閉 |
| Ctrl+F | 検索 |
| Ctrl+M | 複数選択 |
| Ctrl+クリック | 引用（グループの中では行を選ぶ） |
