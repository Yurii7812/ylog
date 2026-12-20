'use strict';
/* global ylog */
// 画面の言葉（日本語・英語）。t('日本語の文', {変数}) で引く。日本語の文がそのまま鍵。
// 英語がない文は日本語のまま出る。

const LANG = (typeof ylog !== 'undefined' && ylog.lang) || 'ja';

const EN = {
  // 吹き出し・ジャーナル
  '続きを書く（Ctrl+クリック）': 'Continue this (Ctrl+click)',
  '（見つからない）': '(not found)',
  'この続きのつながりだけを出す': 'Show only this chain of continuations',
  '連なり': 'Chain',
  '…全文': '…show all',
  '追加先に入れて、印を外す': 'Add to the target and clear the mark',
  '追加先に入れる（印は残す）': 'Add to the target (keep the mark)',
  'あとで整理': 'Sort later',
  '（クリックで ID をコピー）': ' (click to copy the ID)',
  '登録済み {n}': 'indexed {n}',
  '区切り（---）': 'Break (---)',
  '小区切り（-）': 'Small break (-)',
  'この区切りを消す': 'Remove this break',
  '上へ進むと前の日': 'Scroll up for earlier days',
  '印の付いた吹き出しはない': 'No marked notes',
  '見つからない': 'Not found',
  '日付別': 'By date',
  '全期間': 'All time',
  'あとで整理 {n}': 'Sort later {n}',
  '連なり（{c}件・日付をまたいで時系列）': 'Chain ({c} notes, in time order across days)',
  'あとで整理（{n}件）': 'Sort later ({n})',
  'グループはインデックスに移した（元のファイルは old-groups/）': 'Groups were moved into the index (the old files are in old-groups/)',
  'コピーした': 'Copied',
  '左で項目を選ぶか、書き始めてから': 'Pick an index entry on the left, or start writing one first',
  '項目を作った（続けて ← / + で同じ項目に入る）': 'Entry created (← / + keep adding to it)',
  '新しい項目に入れた（Enter で確定）': 'Added to the new entry (Enter to save)',
  '・印を外した': ' · mark cleared',
  '「{x}」に入れた': 'Added to “{x}”',
  '{n}個の吹き出しを削除する？': 'Delete {n} notes?',
  'この吹き出しを削除する？': 'Delete this note?',
  '← インデックスに入れて印を外す': '← Add to index and clear the mark',
  '+ インデックスに入れる': '+ Add to index',
  'あとで整理の印を外す': 'Clear the “sort later” mark',
  'あとで整理の印を付ける': 'Mark to sort later',
  '引用（続きを書く）': 'Quote (continue this)',
  '連なりを表示': 'Show chain',
  '編集': 'Edit',
  '複数選択': 'Select several',
  '削除': 'Delete',
  '{n}個 選択中': '{n} selected',
  '外す': 'Remove',
  '{d} に追加した': 'Added to {d}',
  '「あとで整理」の印を {n}個 全部外す？': 'Clear all {n} “sort later” marks?',
  '{y}年{m}月': '{y} / {m}',
  '月火水木金土日': 'MTWTFSS',
  'やめる': 'Cancel',
  'はい': 'Yes',
  '決める': 'OK',
  // インデックス
  '追加先：書いている新しい項目（Enter で確定）': 'Target: the new entry you are writing (Enter to save)',
  '追加先：「{x}」': 'Target: “{x}”',
  'すべて': 'All',
  'トピック未設定': 'No topic',
  '未細分化': 'not subdivided',
  '（クリックで絞り込む）': ' (click to filter)',
  'トピックを付ける・変える（/ でも）': 'Set or change the topic (or press /)',
  'このトピックの項目はない': 'No entries in this topic',
  '下に書くと、ここに並ぶ': 'Write below; entries appear here',
  '{x} に書く（/ でトピック）': 'Write in {x} (/ for topics)',
  'タイトル・要点・疑問（/ でトピック）': 'Title, key point, question (/ for topics)',
  '追加先にする': 'Make it the target',
  'トピックを付ける…': 'Set topic…',
  'トピックを付ける…（{n}件）': 'Set topic… ({n})',
  'トピックを外す': 'Remove topic',
  'この項目を削除する？（日記の吹き出しは消えない）': 'Delete this entry? (the journal notes stay)',
  '{n}件の項目を削除する？（日記の吹き出しは消えない）': 'Delete {n} entries? (the journal notes stay)',
  'どれ？': 'Which one?',
  '吹き出しを探す': 'Find a note',
  'トピックを付ける（{n}件）': 'Set topic ({n})',
  'トピック': 'Topics',
  '＋ 新しいトピック「{x}」': '+ New topic “{x}”',
  '下に分けていない項目だけ': 'Only entries not put into a subtopic',
  '「{x}」にした': 'Set to “{x}”',
  'トピックを外した': 'Topic removed',
  '名前を変える・移す…': 'Rename / move…',
  '新しい名前（/ で階層。別の親の下へ移すときは、親から書く）': 'New name (/ for levels; to move it under another parent, write the full path)',
  '「{x}」はもうある。一緒にする？': '“{x}” already exists. Merge them?',
  'この下に作る…': 'New subtopic…',
  '「{x}」の下に作るトピック': 'New topic under “{x}”',
  'トピック「{x}」を削除する？ じかに付いている項目は{p}へ、下のトピックは一つ上へ移る（項目は消えない）': 'Delete the topic “{x}”? Its entries move to {p} and its subtopics move up one level (no entries are deleted).',
  '未設定': 'no topic',
  '探す（in:index in:text topic: date: "…" -除く）': 'Search (in:index in:text topic: date: "…" -exclude)',
  'インデックス': 'Index',
  '本文': 'Journal',
  'グループ {g}個を インデックスへ移した（{n}項目・元は old-groups/）': 'Moved {g} groups into the index ({n} entries; the old files are in old-groups/)',
  // 保存の層のエラー
  '空にはできない（消すときは右クリック）': 'It cannot be empty (right-click to delete)',
  '空の項目は作れない': 'An entry cannot be empty',
  '項目がない': 'The entry is gone',
  '自分の下には移せない': 'A topic cannot go under itself',
  '吹き出しがない': 'The note is gone',
  '名前が空': 'The name is empty',
  // index.html
  'トピック（入力欄が空のとき /）': 'Topics (/ when the box is empty)',
  'Esc': 'Esc',
  '探す・新しく作る（↑↓ Enter）': 'Find or create (↑↓ Enter)',
  'ドラッグで幅を変える（ダブルクリックで元に戻す）': 'Drag to resize (double-click to reset)',
  '前のページ': 'Previous page',
  'カレンダー': 'Calendar',
  '次のページ': 'Next page',
  '一番新しいページ': 'Newest page',
  '今日': 'Today',
  'Ctrl+V で貼っても入る': 'You can also paste with Ctrl+V',
  '添付': 'Attach',
  '大区切り': 'Break',
  '小区切り': 'Small break',
  '日付別／全期間を切り替える': 'Switch between by date and all time',
  '「あとで整理」の印を付けた吹き出しだけ': 'Only notes marked “sort later”',
  'インデックスから指されている吹き出しを光らせる': 'Highlight notes the index links to',
  '分類済み': 'Indexed',
  '検索': 'Search',
  '全部外す': 'Clear all',
  '← 入れる': '← Add',
  '+ 入れる': '+ Add',
  '☆ 印': '☆ Mark',
  '引用': 'Quote',
  'ここに書く': 'Write here',
  '使い方': 'How to use',
  // チュートリアル
  '前へ': 'Back',
  '次へ': 'Next',
  '閉じる': 'Close',
  '言語': 'Language',
};

function t(ja, vars) {
  let s = LANG === 'en' && Object.prototype.hasOwnProperty.call(EN, ja) ? EN[ja] : ja;
  if (vars) s = s.replace(/\{(\w+)\}/g, (m, k) => (k in vars ? String(vars[k]) : m));
  return s;
}

// index.html の決まった文字を置き換える
function translateStatic(root = document.body) {
  if (LANG === 'ja') return;
  const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  const nodes = []; while (w.nextNode()) nodes.push(w.currentNode);
  for (const n of nodes) {
    const k = n.nodeValue.trim();
    if (k && EN[k]) n.nodeValue = n.nodeValue.replace(k, EN[k]);
  }
  for (const el of root.querySelectorAll('[title],[placeholder],[data-ph]')) {
    for (const a of ['title', 'placeholder', 'data-ph']) {
      const v = el.getAttribute(a);
      if (v && EN[v]) el.setAttribute(a, EN[v]);
    }
  }
}

// チュートリアル（初めて開いたとき・「?」ボタン）
const TUTORIAL = {
  ja: [
    ['ylog へようこそ', '右はジャーナル（日記）です。下の欄に書いて Enter で送ります（改行は Shift+Enter）。書いたものは、いつも一番下に足されます。保存は日付ごとのふつうの Markdown ファイルです。'],
    ['区切り', '話が変わったら Ctrl+K で区切り（太い二重線）、少しだけ変わったら Ctrl+L で小区切り（破線）。線に乗せると × で消せます。'],
    ['続きを書く・連なり', '吹き出しの左の ↩（または Ctrl+クリック）で、その続きを書けます。続きの吹き出しの引用部分に乗せて「連なり」を押すと、つながった吹き出しだけが日付をまたいで並びます。Esc で戻ります。'],
    ['あとで整理', '大事そうな吹き出しは、乗せると出る ☆ で印を付けておきます。上の「あとで整理」で、印の付いたものだけを読み返せます。'],
    ['インデックス（左）', '左の欄に要点や疑問を書き、右の吹き出しの ← か + を押すと、その吹き出しへのリンクごと項目になります。← は「あとで整理」の印も外し、+ は印を残します。左の項目をクリックすると、そこに続けて入れられます。'],
    ['トピック', 'トピックは項目の分類です。項目に乗せて出るタグのボタン、または入力欄が空のときに / で選びます。/ で階層にできます（例: 思考法/疑問）。左上のボタンで、トピックごとに絞り込めます。'],
    ['見方と探し方', '上の「日付別／全期間」で表示を切り替え、「分類済み」でインデックスに入っている吹き出しを明るくします。Ctrl+F で検索、Ctrl+P で左を開閉、Ctrl+M で複数選択。この案内は「?」でいつでも見られます。'],
  ],
  en: [
    ['Welcome to ylog', 'The right side is your journal. Type in the box at the bottom and press Enter to send it (Shift+Enter for a new line). New notes always go at the bottom. Each day is saved as a plain Markdown file.'],
    ['Breaks', 'When the subject changes, press Ctrl+K for a break (a thick double line); for a small shift, Ctrl+L for a small break (a dashed line). Hover a line and click × to remove it.'],
    ['Continue a note, see the chain', 'Click ↩ to the left of a note (or Ctrl+click it) to write its continuation. Hover the quote in a continuation and click “Chain” to see only the connected notes, across days, in time order. Esc goes back.'],
    ['Sort later', 'When a note looks important, mark it with the ☆ that appears on hover. “Sort later” at the top shows only the marked notes, so you can read them again.'],
    ['The index (left)', 'Write a key point or question in the left box, then click ← or + on a note on the right: the note’s link goes into a new entry. ← also clears the “sort later” mark; + keeps it. Click an entry on the left to keep adding notes to it.'],
    ['Topics', 'Topics classify index entries. Use the tag button that appears when you hover an entry, or press / when the box is empty. Use / for levels (e.g. Thinking/Questions). The button at the top left filters by topic.'],
    ['Viewing and finding', '“By date / All time” at the top switches the view; “Indexed” highlights notes that are in the index. Ctrl+F searches, Ctrl+P opens or closes the left side, Ctrl+M selects several notes. Click “?” to see this guide again.'],
  ],
};
