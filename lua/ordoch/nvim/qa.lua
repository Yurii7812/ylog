-- Q&A（困った時の「あれ、どうするんだっけ」）。gh → Q&A。
-- 質問を選ぶと、下に答えが出る。チュートリアルで覚えた操作を、場面から引けるようにする。
local i18n = require('ordoch.nvim.i18n')
local M = {}

local function L(ja, en) return i18n.lang() == 'en' and en or ja end

local LIST = {
  { '終わりたい（やめたい）', 'How do I quit?',
    'ノーマルモード（Esc を押した状態）で :q と打って Enter。書いた内容は自動で保存されています。',
    'In normal mode (press Esc first) type :q and Enter. What you wrote is saved automatically.' },
  { '今日の日記に戻りたい', 'How do I get back to today\'s journal?',
    'gj を押します。日記が日付順に続いて出て、カーソルは今日の所に来ます。',
    'Press gj. The journal shows in date order and the cursor lands on today.' },
  { '書けない・文字が打てない', 'I cannot type',
    'ノーマルモードのままかもしれません。i を押すと書けます。書き終わったら Esc で戻ります。',
    'You may still be in normal mode. Press i to write, and Esc when done.' },
  { '話題が変わった（区切りたい）', 'The topic changed (how do I split?)',
    'いちばん下で Ctrl+J を押すと、新しいブロック（##）ができます。ブロックには、あとで名前（題）をつけられます。',
    'Press Ctrl+J at the very bottom to start a new block (##). You can name blocks later.' },
  { '画像や URL を貼りたい', 'Paste an image or a URL',
    'Ctrl+V です。画像はノートの中に保存して見える形で、URL はページの題を取って貼ります。gp は文字をそのまま貼ります。',
    'Ctrl+V. Images are saved into the notes; a URL is pasted with the page title. gp pastes plain text as it is.' },
  { 'ノートを探したい', 'Search my notes',
    'gs を押します。i で言葉を打ち、Tab で操作に戻ります。j/k で選び、Enter で右のノートへ移ります。Space で複数選んで l（リンク）・t（グループへ）。Ctrl+X か Q で閉じます。',
    'Press gs. Press i to type, Tab to go back to operations. j/k pick; Enter moves to the note on the right. Space selects several for l (link) or t (group). Close with Ctrl+X or Q.' },
  { '日記とは別に、新しいノートを作りたい', 'Create a standalone note',
    'gn を押して名前を決めると、日記とは独立した、題のあるノートができて開きます。クリップボードの文章を貼ったノートにするなら gN です。',
    'Press gn and name it: a standalone note opens. gN makes one from the clipboard text.' },
  { 'ノートを整理したい（分類・グループ）', 'Organize (tags, groups)',
    'go を押すと、選んでつなぐ画面になります。V で行を選び、t でタグをつけます。分類しなくても、日記はそのまま使えます。',
    'Press go for the organize screen. Select with V and tag with t. You can use the journal without ever organizing.' },
  { 'まだ分類していないものだけ見たい', 'Show only unclassified items',
    'gm です（もう一度で戻る。q でも戻る）。チェックの付いていない [ ] だけを見るには gl、チェック済みも含めるには gL です。',
    'Press gm (again or q to return). For unchecked [ ] items use gl; gL includes the checked ones.' },
  { 'やることリスト（チェックボックス）を作りたい', 'Make a to-do list',
    'gt で「タスク」と打って Enter。「タスク」グループ（と、その下の小グループ）に入れた文章は、済み⇔まだの印（[ ] [x]）が付きます。グループの画面で Space で済みに。gl で未チェックだけ、gL で付いたもの全部→済みだけ。絞り込み中は [ ] でチェックボックスへ動き、gC で切り替えます。',
    'Press gt, type "タスク" (Task) and Enter. Anything in that group (and its subgroups) gets a [ ]/[x] mark. In the group screen, Space marks it done. gl shows unchecked only; gL cycles all checks → done only. While filtering, [ ] jumps between checkboxes and gC toggles.' },
  { '記事などを組み立てたい（整理グループ）', 'Build an article (organize groups)',
    'gt でグループを打ち、Ctrl+S を押すと役割の一覧（役割なし・構成・結論・登録した役割）。1〜9 で選ぶと、「グループ名-整理」に入ります（無ければ自動で作ります）。整理グループの画面は 結論 → 登録した役割 → 構成 の順に並びます。',
    'In gt, type a group and press Ctrl+S for the role list (none, structure, conclusion, your roles). Press 1-9 and it goes into "group-organize" (created if missing). That screen orders conclusion, your roles, then structure.' },
  { '各行に書いた時刻を見たい', 'See when each line was written',
    'gH（表示設定）の「行の時刻」で、行の先頭の時刻の表示と非表示を切り替えます。',
    'In gH (display settings), toggle "Line times" to show or hide the time at the start of each line.' },
  { '別のアプリ（Typora など）で開きたい', 'Open the note in another app',
    'ge です。使うアプリは gh の「ge で開くアプリ」で決めます（空なら、その OS の標準のアプリ）。',
    'ge. Choose the app in gh → "App for ge" (empty = your OS default).' },
  { '選んだところだけを、人に見せたい・別のアプリで読みたい', 'Share or read just the selection',
    'go で選んでから、ge で選んだものだけを一時ファイルにして、決めたアプリで開きます。gE は、画像まで含めた 1 つの HTML にして、ブラウザで開きます（~/ylog-exports に残ります。メールで送ってもそのまま見えます）。',
    'Select in go, then ge opens only the selection as a temporary file in your app. gE writes one self-contained HTML (images included) and opens it in the browser (kept in ~/ylog-exports).' },
  { 'AI（Claude など）に使わせたい', 'Let an AI use my notes',
    'gh → MCP で設定します。初めは「読むだけ」です。AI が勝手にタグやグループを変えることは、設定でできないようにしてあります。',
    'Set it up in gh → MCP. It starts read-only. An AI can never change tags or groups unless you allow it in the settings.' },
  { '別のパソコンやスマホと同じノートにしたい', 'Use the same notes on another device',
    'gh → 同期 で、共有するフォルダか、クラウド（rclone）を決めます。',
    'In gh → Sync choose a shared folder or a cloud (rclone).' },
  { '消してしまった・前の状態に戻したい', 'I deleted something / go back',
    'gh → バックアップ・復元 に、消したノートと前の版、ノート全体の控えがあります。',
    'gh → Backup / restore has deleted notes, previous versions and full backups.' },
  { 'キーを全部見たい・忘れた', 'Show every key',
    '? で、いまの画面で使えるキー。g? で、全部のキーの一覧が出ます。下の説明の量は gh の「操作説明」で変えられます。',
    '? shows keys for this screen; g? shows all of them. The amount of hints at the bottom is set in gh → Hints.' },
  { 'もう一度チュートリアルをやりたい', 'Do the tutorial again',
    'gh → チュートリアル で、最初から、または章ごとに復習できます。本物のノートには触りません。',
    'gh → Tutorial: start over or review by lesson. Your real notes are not touched.' },
  { 'この Q&A にないこと', 'My question is not here',
    'gh → チュートリアルの復習で、その章を見直してください。それでも分からない時は、AI に MCP 経由で「ylog の使い方」を聞くこともできます（マニュアルを読めます）。',
    'Review the lesson in gh → Tutorial. An AI connected through MCP can also read the manual and answer.' },
}

function M.screen_items()
  local items = {}
  for _, q in ipairs(LIST) do
    items[#items + 1] = { text = L(q[1], q[2]), desc = L(q[3], q[4]), action = function() end }
  end
  return items
end

M.count = #LIST

return M
