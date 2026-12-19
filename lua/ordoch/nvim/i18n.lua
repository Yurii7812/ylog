-- 画面の言葉（仕様書 19：設定で日本語 / English）。
-- 日本語の文をそのまま鍵にする。英語が無い文は日本語のまま出す（出ないより良い）。
local M = {}

local en = {
  -- 操作説明（キー＋説明はまとめて1つ）
  ['gj 今日'] = 'gj today', ['gj 今日（Ctrl+J も）'] = 'gj today (Ctrl+J too)', ['gk 区切り'] = 'gk block', ['gK 小区切り'] = 'gK sub-block',
  ['ga 名前'] = 'ga name', ['gt タグ'] = 'gt tag', ['gl リンク'] = 'gl link', ['gr リプライ'] = 'gr reply',
  ['gs 検索'] = 'gs search', ['go 整理'] = 'go organize', ['gc 連なり'] = 'gc thread',
  ['gi Index'] = 'gi Index', ['Tab 次のリンク'] = 'Tab next link', ['Enter 開く'] = 'Enter open',
  ['BS 戻る'] = 'BS back', ['gA 大ブロックの名前'] = 'gA outer block name', ['gN ノートの名前'] = 'gN note name', ['ga 見出しの名前'] = 'ga heading name', ['gN グループの名前'] = 'gN group name', ['gT 所属の編集'] = 'gT edit groups', ['gA 表示名'] = 'gA display name', ['gT 所属'] = 'gT groups', ['表示名を付ける所属（tag の行）の上で押します'] = 'Press this on a tag line (a membership)', ['このグループの中での表示名: '] = 'Name inside this group: ',
  ['gR 今日にリプライ'] = 'gR reply today', ['gC チェック'] = 'gC checkbox',
  ['] 次の見出し'] = '] next heading', ['[ 前の見出し'] = '[ previous heading',
  ['↑ あと'] = '↑', ['↓ あと'] = '↓', ['件'] = 'more', ['アウトライン'] = 'outline',
  ['za たたむ'] = 'za fold', ['gn 資料'] = 'gn material', ['gp 貼る'] = 'gp paste', ['資料'] = 'Materials', ['資料の名前: '] = 'Material name: ', ['資料「%s」を作りました（%d 行）'] = 'Created material "%s" (%d lines)', ['画像を取り出せませんでした'] = 'Could not read the image',
  ['書いている'] = 'WRITING', ['Ctrl+K 区切り'] = 'Ctrl+K block', ['Ctrl+L 小区切り'] = 'Ctrl+L sub-block',
  ['Ctrl+J 今日の最後に区切り'] = 'Ctrl+J new block today', ['Esc 戻る'] = 'Esc back',
  ['y コピー'] = 'y copy', ['d 削除'] = 'd delete', ['Enter 実行'] = 'Enter run',
  ['Enter 決める'] = 'Enter choose', ['↑↓ 選ぶ'] = '↑↓ select', ['Esc やめる'] = 'Esc cancel',
  ['Enter 付ける（無ければ作る）'] = 'Enter tag (creates if new)', ['親/子 で階層'] = 'parent/child for nesting',
  ['x 外す'] = 'x remove', ['Space 選ぶ'] = 'Space select', ['Enter グループを開く'] = 'Enter open group',
  ['Esc 閉じる'] = 'Esc close', ['Enter リンク'] = 'Enter link', ['Enter リプライ'] = 'Enter reply',
  ['Tab 次'] = 'Tab next', ['r 改名'] = 'r rename', ['gC チェック付き⇔普通'] = 'gC checklist on/off',
  ['Space 済み⇔まだ'] = 'Space done/undone', ['go 整理'] = 'go organize',
  ['t 入れる'] = 't add', ['T 外す'] = 'T remove', ['M 移す'] = 'M move', ['X 解体'] = 'X dissolve',
  ['C チェック'] = 'C checklist', ['Enter 下へ'] = 'Enter go in', ['BS 上へ'] = 'BS go up', ['選んだもの %d'] = '%d selected', ['m 未所属'] = 'm ungrouped', ['x 分類不要'] = 'x no tag needed',
  ['m 全部'] = 'm show all', ['Esc 終わる'] = 'Esc quit', ['q 終わる'] = 'q quit', ['V 選ぶ'] = 'V select',
  ['日記がまだありません'] = 'No journal entries yet',
  ['Enter 変える'] = 'Enter change', ['何かキーを押すと終わります'] = 'Press any key to quit',
  ['Konsole を開き直すと、この大きさになります'] = 'This size takes effect after reopening Konsole',
  ['文字の大きさは Konsole でだけ変えられます。ほかの端末では端末の設定で変えてください'] = 'Font size can only be changed in Konsole. In other terminals, use the terminal settings',
  ['Tab このノート/全部'] = 'Tab this note/all', ['l リンク'] = 'l link', ['r リプライ'] = 'r reply',
  ['R 今日にリプライ'] = 'R reply today', ['→ 本文へ'] = '→ to text', ['← 一覧へ'] = '← to list',
  ['j/k 選ぶ'] = 'j/k select', ['Enter 選ぶ'] = 'Enter select', ['←→ 変える'] = '←→ change',
  ['n 次へ'] = 'n next', ['q やめる'] = 'q quit',
  -- 画面の文字
  ['日記'] = 'Journal', ['# 日記'] = '# Journal', ['（候補なし）'] = '(no matches)', ['新しく作る'] = 'create new',
  ['（タグなし）'] = '(no tags)', ['名前なし'] = 'untitled', ['タグ: '] = 'Tag: ', ['リンク: '] = 'Link: ',
  ['リプライ: '] = 'Reply to: ', ['検索: '] = 'Search: ', ['新しい名前: '] = 'New name: ',
  ['グループがありません'] = 'No such group', ['リンク先がありません: '] = 'Link target not found: ',
  ['このノート'] = 'this note', ['全部'] = 'all', ['分類不要'] = 'no tag needed',
  ['開く'] = 'Open', ['チュートリアル'] = 'Tutorial', ['設定'] = 'Settings', ['戻る'] = 'Back',
  ['ノートの置き場'] = 'Notes folder', ['言葉'] = 'Language', ['文字の大きさ'] = 'Font size',
  ['起動画面'] = 'Start screen', ['行の時刻'] = 'Line times', ['動く'] = 'Move', ['書く'] = 'Write', ['選ぶ・つなぐ（go）'] = 'Select and relate (go)', ['整理する'] = 'Organize', ['探す・取り込む'] = 'Search and import', ['設定・ヘルプ'] = 'Settings and help', ['そのほか'] = 'Other', ['c 連なり'] = 'c chains', ['c 本文'] = 'c bodies', ['C 連なり'] = 'C chains', ['連なり表示'] = 'chain view', ['余分な空行の整理'] = 'Tidy blank lines', ['する'] = 'on', ['しない'] = 'off', ['出す'] = 'show', ['出さない'] = 'skip', ['端末のまま'] = 'terminal default',
  ['行の時刻を出します'] = 'Line times shown', ['行の時刻を隠します'] = 'Line times hidden',
  ['開けるノートの画面ではありません'] = 'This screen is not a note', [' で開きました'] = ' opened', ['既定のアプリで開きました'] = 'Opened in the default app',
  ['gm 未所属だけ'] = 'gm ungrouped only', ['gM 外したものだけ'] = 'gM excluded only', ['gl 未チェックだけ'] = 'gl unchecked only', ['gL チェック全部'] = 'gL all checks', ['gL 済みだけ'] = 'gL done only', ['gx 外す'] = 'gx exclude', ['q 戻る'] = 'q back', ['gn 新しいノート'] = 'gn new note', ['ジャーナルの画面で使います'] = 'Use this in the journal screen', ['ノートの名前: '] = 'Note name: ', ['グループの名前に / は使えません'] = 'A group name cannot contain /', ['同じ名前のグループがあります'] = 'A group with that name already exists',
  ['ge で開くアプリ'] = 'App for ge', ['既定のアプリ'] = 'default app',
  ['画像を取ってこられませんでした'] = 'Could not download the image', ['貼れるもの（画像・文字）がクリップボードにありません'] = 'Nothing to paste (image or text) on the clipboard',
  ['困った時のよくある質問'] = 'Frequently asked questions',
  ['選んだ '] = 'Opened ', [' 件を一時ファイルで開きました'] = ' selected item(s) as a temporary file',
  ['書き出すものがありません（go で選ぶか、ブロックの上で押します）'] = 'Nothing to export (select in go, or press on a block)',
  ['書き出しました: '] = 'Exported: ', ['見つからない画像'] = 'missing images', ['ほか'] = 'and', [' 件'] = ' item(s)',
  ['選んだ所を1つの HTML に書き出す'] = 'Export the selection as one HTML file', ['外のアプリで開く'] = 'Open in an external app',
  ['日本語'] = '日本語', ['Structured Journaling'] = 'Structured Journaling',
  ['（Konsole だけ）'] = '(Konsole only)',
  ['ほかの %s がこのノートを開いています'] = 'Another %s is already using these notes',
  ['前の版（tsuzuri）がこのノートを開いています。閉じてから開いてください'] = 'The old version (tsuzuri) has these notes open. Close it first',
  ['済みが %d 件あります。外すなら yes: '] = '%d items are done. Type yes to turn the checklist off: ',
  ['%s を解体する？ 中身は 1 つ上へ戻る。yes: '] = 'Dissolve %s? Its contents move up one level. yes: ',
  ['移す先: '] = 'Move to: ', ['入れる先: '] = 'Add to: ',
  ['言語'] = 'Language', ['操作説明'] = 'Key hints', ['同期'] = 'Sync', ['バックアップ・復元'] = 'Backup & restore',
  ['全表示'] = 'Full', ['簡易表示'] = 'Short', ['非表示'] = 'Off',
  ['j/k 選ぶ'] = 'j/k select', ['←→ 変える'] = '←→ change', ['Enter 開く・決める'] = 'Enter open/choose', ['q 閉じる'] = 'q close',
  ['BS 設定へ'] = 'BS settings', ['gq やめる'] = 'gq stop', ['Enter 次へ'] = 'Enter next', ['Enter 始める'] = 'Enter begin',
  [':q 終わる'] = ':q quit', ['gh 設定'] = 'gh settings', ['? 操作説明'] = '? all keys', ['? 続き'] = '? more',
  ['Ctrl+K 区切り'] = 'Ctrl+K block', ['? 説明'] = '? details', ['Enter 書く・開く'] = 'Enter write/open', ['Tab 候補を入れる'] = 'Tab fill in', ['BS 戻る'] = 'BS back',
  ['この端末では ylog から文字の大きさを変えられません。端末の設定で変えてください（Ctrl++ / Ctrl+- で変わる端末が多いです）'] = 'This terminal cannot be resized from ylog. Use the terminal\'s settings (Ctrl++ / Ctrl+- in most terminals)',
  ['外でも同じ所が書き換えられていました。書いている方を残し、外の版は gh → バックアップ・復元 → 合わせられなかった文章 にあります'] = 'The same text was also changed outside. Your version is kept; the other is in gh → Backup & restore → Conflicts',
}

function M.lang()
  local ok, s = pcall(require, 'ordoch.nvim.settings')
  return ok and s.get('lang') or 'ja'
end

--- 文を今の言葉にする
function M.t(s)
  if M.lang() == 'en' then return en[s] or s end
  return s
end

--- 書式つき（%d など）
function M.f(s, ...)
  return string.format(M.t(s), ...)
end

M.en = en
return M
