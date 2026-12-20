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
  '閉じる': 'Close',
  '言語': 'Language',
  // 設定
  '設定': 'Settings',
  '日記のフォルダ': 'Journal folder',
  '別のフォルダに変える…': 'Use another folder…',
  'フォルダを開く': 'Show folder',
  'いまは環境変数 YLOG_DIR のフォルダを使っている': 'The folder from the YLOG_DIR environment variable is in use',
  '前に使ったフォルダ': 'Recent folders',
  '練習する（触りながら覚える）': 'Practice (learn by doing)',
  '練習用の一時フォルダで動かす。本物の日記には書かない。終わると消える。': 'Runs in a temporary practice folder. Nothing is written to your journal, and the folder is removed when you finish.',
  'フォルダがない': 'The folder is gone',
  // 練習
  'ylog へようこそ': 'Welcome to ylog',
  '練習用のフォルダで、実際に触りながら使い方を覚えられます（5分くらい）。本物の日記には書きません。あとから ⚙ の設定でも始められます。': 'Learn by actually using it, in a practice folder (about 5 minutes). Nothing is written to your journal. You can also start it later from ⚙ Settings.',
  'あとで': 'Later',
  '実際に触りながら使い方を覚えられます（5分くらい）。練習で書いたものを残しますか？': 'Learn by actually using it (about 5 minutes). Do you want to keep what you write while practicing?',
  '残さない': 'Don’t keep',
  '練習用の一時フォルダで練習する。本物の日記には書かない。終わると消える。': 'Practice in a temporary folder. Nothing is written to your journal, and the folder is removed when you finish.',
  '残す': 'Keep',
  'いまの日記でそのまま練習する。書いたもの・区切り・印・インデックスの項目は残る。': 'Practice in your current journal. Notes, breaks, marks and index entries you make stay.',
  'おしまいです。日記のフォルダや言語は、右上の ⚙ で変えられます。練習で書いたものは、そのまま残っています（要らなければ右クリックで消せます）。': 'That’s all. Change the journal folder or language with ⚙ at the top right. What you wrote while practicing stays (right-click to delete anything you don’t want).',
  '練習する': 'Practice',
  '練習': 'Practice',
  '飛ばす': 'Skip',
  '練習をやめる': 'Quit practice',
  '終わる': 'Finish',
  '下の欄に、いま思っていることを何か書いて Enter で送ってください（改行は Shift+Enter）。': 'Type whatever is on your mind in the box at the bottom and press Enter to send it (Shift+Enter for a new line).',
  'もう一つ書いてみましょう。書いたものは、いつも一番下に足されます。': 'Write one more. New notes always go at the bottom.',
  '話が変わったら区切りを入れます。Ctrl+K を押してください（上の「大区切り」でも）。': 'When the subject changes, add a break. Press Ctrl+K (or “Break” at the top).',
  '少しだけ話が変わったときは小区切り。Ctrl+L を押してください。線に乗せると出る × で消せます。': 'For a small shift, add a small break: press Ctrl+L. Hover a line and click × to remove it.',
  'あとで見返したい吹き出しに印を付けます。吹き出しにマウスを乗せて、右下の ☆ を押してください。': 'Mark a note you want to come back to: hover it and click the ☆ at its bottom right.',
  '左はインデックスです。左下の欄に要点や疑問を一言書いて（Enter は押さずに）、右の吹き出しに乗せて出る ← を押してください。その吹き出しへのリンクごと、項目になります。': 'The left side is the index. Type a key point or question in the box at the bottom left (don’t press Enter), then hover a note on the right and click ←. It becomes an entry with a link to that note.',
  '項目にトピック（分類）を付けます。項目に乗せて右上のタグの形を押し、名前を打って Enter（新しく作れます）。/ で階層にできます（例: 練習/はじめて）。': 'Give the entry a topic: hover it, click the tag at its top right, type a name and press Enter (new topics are created). Use / for levels (e.g. Practice/First).',
  '左上のボタンで、トピックごとに絞り込めます。押してトピックを選び、そのあと「すべて」に戻してください。': 'The button at the top left filters by topic. Click it, pick a topic, then go back to “All”.',
  '吹き出しの続きを書けます。吹き出しを Ctrl+クリック（または左に出る ↩）して、下の欄に続きを書いて送ってください。': 'You can continue a note: Ctrl+click it (or click the ↩ on its left), then write the continuation below and send it.',
  '続きの吹き出しの引用に乗せて「連なり」を押すと、つながった吹き出しだけが並びます。押してみてください。': 'Hover the quote in the continuation and click “Chain” to see only the connected notes. Try it.',
  'Esc（または ×）で元に戻ります。': 'Press Esc (or ×) to go back.',
  '「あとで整理」を押すと、☆ の印を付けた吹き出しだけが出ます。押して、見たら Esc で戻ってください。': '“Sort later” shows only the notes marked with ☆. Click it, look, then press Esc to go back.',
  'Ctrl+F で検索します。押して何か探し、Esc で閉じてください。': 'Ctrl+F searches. Open it, look for something, then press Esc to close it.',
  'おしまいです。日記のフォルダや言語は、右上の ⚙ で変えられます。「終わる」で練習用のフォルダを消して、本物の日記に戻ります。': 'That’s all. Change the journal folder or language with ⚙ at the top right. “Finish” removes the practice folder and returns to your journal.',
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
