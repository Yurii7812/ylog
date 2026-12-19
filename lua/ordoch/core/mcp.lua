-- MCP（AI がノートを使うための入口）の中身（純粋な Lua。JSON の読み書きと通り道は外で）。
-- the-note の MCP・AI向けマニュアル・決まりを引き継ぐ（2026-12-15 ylog 修正 12）。
--
-- 考え方「Write yourself」: 書くのは利用者。AI は探す・読む・つながりをたどる手伝いをする。
--   ・何かする前に read_manual を読ませる。マニュアルが変わったら、読み直すまでほかの道具を断る
--   ・許すこと（利用者が gh で決める）: read 読むだけ（はじめ）/ journal 日記に書き足すまで / organize タグを付けるまで
--   ・自分の判断で書き換えない（頼まれた範囲だけ rewrite）。勝手な分類・タグ付けもしない
--   ・書く時は、読んだ時と中身が変わっていないかを確かめてから書く（編集中の文章を上書きしない）
--
-- 渡すもの: fs（Index と同じ: list/head/read/mtime/exists/write）, vault, hash(s), today() -> 'YYYY-MM-DD',
--           policy() -> { basic, ops, clients, deny_groups, custom }（下の「権限」）, lang() -> 'ja'|'en', version
local Index = require('ordoch.core.index')
local journal = require('ordoch.core.journal')
local rel = require('ordoch.core.rel')
local parse = require('ordoch.core.parse')
local thread = require('ordoch.core.thread')

local M = {}
M.__index = M

-- 権限（仕様 13.2）。基本の5項目は独立に入り切りできる。詳細設定（道具ごとの 許可/禁止/都度確認・グループの範囲・
-- 接続先ごと・書き換えの相手）は同じ仕組みの上に重なる。強制はここ（サーバー側）。AI から変える道具は無い。
--   policy() -> { basic = {read=,append=,rewrite=,relate=,organize=}, ops = {道具名 = 'allow'|'deny'|'ask'},
--                 clients = { ['local'|'remote'] = { basic = {...} } }, deny_groups = {グループのファイル名...},
--                 custom = '利用者のカスタム指示' }
--- 中の文章がこの数以上になったグループは「増えている」（分けるかどうか、利用者に聞く目印）
M.BIG_GROUP = 30
M.CATS = { 'read', 'append', 'chat', 'rewrite', 'relate', 'organize' }
M.CAT_NAMES = {
  read = '読み取り（探す・読む・つながりをたどる）',
  append = '書き足し（今日の日記の最後に足す・新しいノートを作る）',
  chat = 'AI の資料のノートにだけ追記（AI チャットの記録・AI 向けマニュアル）',
  rewrite = '書き換え（今ある文章を直す）',
  relate = 'リンク・リプライ関係の操作',
  organize = 'タグ・グループの操作',
}
--- 権限の名前の、（ ）の前まで。日本語は1文字が3バイトなので、文字の途中で切らないよう「（」を文字列として探す
function M.cat_short(cat)
  local name = M.CAT_NAMES[cat]
  local i = name:find('（', 1, true)
  return i and name:sub(1, i - 1) or name
end
M.DEFAULT_BASIC = { read = true, append = true, chat = true, rewrite = false, relate = true, organize = true }

--- 保存した設定（mcp の表）から policy を作る。昔の perm（read/journal/organize）も読める
function M.policy_from(c)
  c = type(c) == 'table' and c or {}
  local basic = {}
  if type(c.basic) == 'table' then
    for _, k in ipairs(M.CATS) do basic[k] = c.basic[k] == true end
    if c.basic.read == nil then basic.read = true end
    if c.basic.chat == nil then basic.chat = true end
    if c.basic.append == nil then basic.append = true end -- 「これ入れといて」は、頼まれた時だけ使う -- 資料の記録は、何も言わなければ使える（日記の最後に入る）
  else
    basic = { read = true, append = true, chat = true, rewrite = false, relate = true, organize = true }
    if c.perm == 'journal' or c.perm == 'organize' then basic.append = true end
  end
  local d = type(c.detail) == 'table' and c.detail or {}
  return { basic = basic, ops = d.ops, clients = d.clients, deny_groups = d.deny_groups, custom = type(d.custom) == 'string' and d.custom or nil }
end

--- 今の設定から、道具 name をこの接続先でさせてよいか: 'allow' | 'deny' | 'ask'
function M:decide(name)
  local t = M.TOOLS[name]
  if not t then return 'deny' end
  local pol = (self.policy and self.policy()) or { basic = M.DEFAULT_BASIC }
  local origin = self.origin or 'local'
  local basic = pol.basic or M.DEFAULT_BASIC
  local c = pol.clients and pol.clients[origin]
  if c and c.basic then basic = c.basic end
  local op = pol.ops and pol.ops[name]
  if op == 'allow' or op == 'deny' or op == 'ask' then return op end
  if t.cat == 'read' or not t.cat then return basic.read ~= false and 'allow' or 'deny' end
  -- 「書き足し」を許していれば、それより狭い「AI の資料のノートにだけ追記」も許している
  if t.cat == 'chat' and basic.append then return 'allow' end
  return basic[t.cat] and 'allow' or 'deny'
end

--- 設定の言い表し（AI に見せる）
function M:summary()
  local pol = (self.policy and self.policy()) or { basic = M.DEFAULT_BASIC }
  local basic = pol.basic or M.DEFAULT_BASIC
  local c = pol.clients and pol.clients[self.origin or 'local']
  if c and c.basic then basic = c.basic end
  local on = {}
  for _, k in ipairs(M.CATS) do if basic[k] or (k == 'read' and basic.read == nil) then on[#on + 1] = M.cat_short(k) end end
  return #on > 0 and table.concat(on, '・') or '何も許していません'
end

local function denied_set(self)
  local pol = (self.policy and self.policy()) or {}
  local set = {}
  for _, f in ipairs(pol.deny_groups or {}) do set[f] = true end
  return set, next(set) ~= nil
end

--- n（のユニット u）が、AI に見せないグループに入っているか
local function hidden(self, n, u)
  local set, any = denied_set(self)
  if not any then return false end
  local function check(unit)
    for _, r in ipairs(unit and unit.rels or {}) do if r.kind == 'tag' and set[r.file] then return true end end
  end
  if n.kind == 'group' and set[n.file] then return true end
  if check(u) then return true end
  for _, v in ipairs(n.units or {}) do
    -- ノート全体の題への分類は中の全部に及ぶ。ノート全体を読む時（題の単位）は、中のどれかが見せない所なら断る
    if (v.level == 1 or (u and u.level == 1)) and check(v) then return true end
  end
  return false
end

M.INSTRUCTIONS = [[ylog は利用者の構造化ジャーナリングのノート（Neovim のアプリ。1ファイル1ノート・Markdown）。
- 何かする前に、必ず read_manual で「AI向けマニュアル」を読み、その決まりに従う。マニュアルが更新されると、read_manual 以外の道具は断られる（読み直すまで使えない）。
- 書くのは利用者。AI は、探す・読む・つながり（リンク・リプライ・グループ）をたどる手伝いをする。
- 自分の判断で利用者の文章を書き換えない（自動の修正・要約・添削も禁止。頼まれた時だけ、頼まれた範囲を。誤りや改善点は変えずに指摘する）。勝手に分類・タグ付けもしない。日記への書き足し（journal・reply）とタグ（add_tag）は、利用者が頼んだ時だけ、利用者が許している範囲で。
- 利用者の発言（音声入力も、AI とのチャットでの音声入力も）を書く時は、内容も表現も変えず、まず適度な改行を入れ、内容によっては（話題が変わる所など）空行も入れる。直すのは改行と空白だけ（文字は1つも変えない）。迷う所は利用者に聞いてよい。聞くほどでなければ、無理に整えなくてよい。
- 利用者は日本語で書く。新しく書くものも日本語で。]]

M.MANUAL = [[# ylog の AI向けマニュアル（組み込み）

## ノートの形
- 1ファイル1ノートの Markdown。ファイル名は作った時刻の14桁（例 20261215093000.md）。
- 日記は先頭の YAML に `diary: YYYY-MM-DD`。題は `# 2026-12-15` か、名前付きの `# 2026-12-15-数学と哲学`。
- グループは YAML に `type: group`。グループの中のグループは、題の下の `tag:` で親を指す。
- `## 名前` でブロック（話のまとまり）、`### 名前` で小ブロック。名前の無い `##` / `###` は区切りだけ。
- 見出しのすぐ下に、関係の行を1行ずつ:
  - `reply: [名前](ファイル.md#見出し)` … この文章が、どの文章へのリプライ（続きの考え）か
  - `tag: [グループの道](グループ.md)` … 所属するグループ
  - `tag: -` … 分類不要
- 本文中のリンクは `[名前](ファイル.md#見出し)`（見出しの空白は %20）。ID は使わない。
- バックリンク（どこから指されているか）は書かれていない。プログラムが計算する。

## 構造化ジャーナリング
- 利用者は、まず分類を考えずに日記に書き、話が変わったら区切る。名前は必要になったら付ける。
- 分類（タグ・グループ）は、書いた後で利用者が自分でする。細かくしすぎない。
- 過去の文章を読み返し、リプライで考えを続ける。reply の連なり（thread）は、日をまたいだ1つの考えの流れ。
- 書くことと整理することを分ける。最初からすべてを整理しない。

## AI の決まり（Write yourself）
- AI は「探す・読む・たどる」を手伝う。利用者の代わりに考えをまとめ直したり、ノートを作り替えたりしない。
- 頼まれていないのに、分類・タグ付けをしない。タグ・グループの操作（add_tag）は、利用者が設定で許していない限りできない（初期はオフ）。許していても、頼まれた時だけ。
- **AI は、自分の判断で利用者の文章を書き換えてはならない。**
  - 書き換えの権限が有効でも、自動的な修正・要約・添削はしない。
  - 利用者が明示的に書き換えを頼んだ時だけ、頼まれた範囲（rewrite）を書き換える。AI が作ったノートに限らず、利用者のノートも同じ（書き換えの権限が許されている時）。改行だけの直しも頼まれればできる。
  - 範囲の外、見出し・タグ・リプライなどの関係は変えない。
  - 改善点や誤りを見つけても、文章は変えず、利用者に指摘する。
- 名前のないブロック（## だけの見出し）は、「ファイル.md##3」（ノートの中で上から3番目の ## / ###）で指す。検索・グループの中・つながりの結果に、この書き方で出る。heading には「#3」を渡してもよい。
- delete_block: 利用者が「このブロックを消して」と頼んだ時だけ（書き換えの権限が許されている時）。ノートの題・グループは消せない。変更前の版は自動バックアップに残る。
- 書き込む文章は、改行と空白以外は1文字も変えない（変わる場合は ylog が書き込みを断る）。
- 続き: 「これ書いといて」で書いた文章の続きを書く時、続きの中身が違う話なら、新しい `##` にして、元の `##` へのリプライ（reply の行）でつなぐ（append_chat の続きの利用者の言葉は、自動でそうなる）。
- journal: 利用者が「日記に書いておいて」「これ入れといて」「これだけ入れといて」と頼んだ時だけ。頼まれた文章だけを入れる（チャットでなくても使う。資料のリンクなどは付けない）。過去の文章の続きなら reply_to を付けてリプライでつなぐ。内容も表現も変えずに書く。意味のまとまり（話題・文の切れ目）ごとに適切に改行を入れる。
- set_custom_instructions: 利用者が「カスタム指示をこう変えて」と頼んだ時だけ。今の内容は上に出ている。頼まれた変更だけを入れ、ほかは変えない。許されていない権限や道具の設定は、これでは変えられない。
- append_chat（AI チャットの記録。資料のノート）: 利用者との AI チャットだけ、資料のノートに記録する。資料のノートには、AI の発言も利用者の発言も、話者を付けた小ブロック（`### 話者: 題`）で、言ったとおりに入れる（直すのは音声入力の改行と空白だけ）。題は質問ごと・要点ごとに付ける。項目（ai・role・text・title・reply_to）だけを渡し、見出しは ylog が組み立てる。同じチャットは同じノートの末尾に追記する。entries で会話の全部を1回の呼び出しにまとめられる（効率的）。作ったノートは覚えている。覚えていなければ、直近の AI チャットの一覧が返るので、利用者に「このノートの続きですか」と確かめてから note を渡す。続きでなければ new=true）。人との会話は特別扱いせず、日記の普通のブロックにする。AI の出した文章は全部「資料」（話者は AI）。利用者の言葉は、利用者が「これ書いといて」と頼んだ時だけ、話者を本人にして書く。日記には、資料の見出しへのリンクと利用者自身の言葉だけを書く。
- write_manual: 利用者が頼んだ時だけ。題が「AI向けマニュアル」のノート（無ければ作る）の本文を丸ごと置き換える。このノート以外は書けない（AI に書かせる唯一の例外）。変えたら read_manual を読み直す。
- new_note: 利用者が「新しいノートを作って」と明示的に頼んだ時だけ。日記とは別のノート（gn と同じ）。題と本文を、言い換えずに書く。改行は journal と同じ。新しいブロック（`##`）として今日の日記の最後に入る。
- reply: 利用者が、ある文章の続きを日記に書いてと頼んだ時だけ。今日の日記に、その文章へのリプライとして入る。
- add_link: 続きではないが文脈のある時に使う。「前に話した〜」と言われた時や、文脈に頼っている文章（前の話を踏まえている）の時。search で該当の文章を探し、利用者に確かめてから、今日の日記の最後のブロックにリンクを足す（印つき。確認の一覧に出る）。
- リプライとリンクの使い分け: 続きかどうかは、言葉の形ではなく文脈で判断する（話の流れが前の文章から続いているか）。続きの話はリプライ（reply / journal の reply_to）。続きではないが文脈がある話はリンク（add_link）。迷えば聞く。
- add_tag: 利用者が、ある文章をあるグループに入れてと頼んだ時だけ。グループが無ければ new_group=true で作れる（最初の1回は利用者の確認が出る。断られたら作らない）。AI が付けたタグ・リプライには印（~ai）が付く。作業の最後に ai_changes の結果をそのまま見せる（「タグ3・リプライ2」「付けたタグ」「他候補:」つき）。「これでいいですか？」と聞く。直すものがあれば番号で聞いて confirm_ai_changes の undo に渡す。問題なければ、そのまま（undo なし）で確定する。
- グループとタグは同じもの（グループに入れる = タグを付ける）。入れる先は、広いグループから狭いグループへ: まず広い（上の）グループに入れ、増えてから、狭い（下の）グループに分ける。
- グループは、最初は広めにする（細かく作りすぎない）。中の文章が増えたグループは、big_groups（と groups の【増えています】）で分かる。見つけたら「このグループが増えています。分けますか？」と聞き、分け方の案（小グループの名前と、入れる文章）を見せて「これでいい？」と確かめる。修正がなければ OK ということなので、split_group でそのとおりに分ける。修正があれば直して、もう一度見せる。
- 資料（AI が出した調べもの・長い答え・まとめ）は、利用者が「資料にして」「残しといて」と頼んだ時だけ append_chat で記録する（頼まれていないのに作らない）。グループには入れない。日記の一番下に普通のブロックが自動で作られる: `## AI がつけた題`、資料へのリンク、利用者が「書いといて」と言ったものがあればその言葉。同じ話の続きは、同じ資料のノートと、日記のそのブロックに追記される（entries で1回にまとめられる）。
- 許されていない道具は断られる。その時は、何をしたかったかを利用者に伝える。設定を変えるよう勧めない。
- 書こうとした時に「中身が変わっていました」と断られたら、読み直してからやり直す（利用者がちょうど書いている）。
- 変えた所は、ノートの題と見出しで利用者に知らせる。
- 利用者が「整理して」と言った時は、手書きのブロックの整理も全部やる。unorganized で、タグもリプライも付いていない手書きのブロックを取り、本文と直前のブロック・前後の日の流れから、タグ（add_tag）・リプライ（続きの話のときだけ）・リンク（前に話した話のとき add_link）を付ける。付けたら ai_changes の形で、付けたもの・他候補をまとめて見せ「これでいいですか？」と聞く。修正がなければ OK で確定。言われなければやらない。手書きの文章そのものは変えない。
- 日記に入れるブロックには、必ず自分で見出し（title / journal_title）を付ける。見出しは、その話の主張を一言で表す（例「無駄を減らすことが洗練になる」）。話の主題で付け、途中の余談（ylog や MCP の仕組み・マニュアルの話など）は、主題でない限り題にしない。
]]

function M.new(o)
  local self = setmetatable({}, M)
  for k, v in pairs(o) do self[k] = v end
  self.index = Index.new(o.fs, o.vault)
  self.seen = {}
  return self
end

function M:idx()
  self.index:refresh()
  return self.index
end

---------------------------------------------------------------------------
-- マニュアル
---------------------------------------------------------------------------
function M:manual_text()
  local out = { M.MANUAL }
  local agents = self.fs.read(self.vault .. '/AGENTS.md')
  if agents then out[#out + 1] = '# vault の AGENTS.md\n\n' .. table.concat(agents, '\n') end
  local idx = self:idx()
  local names = {}
  for f in pairs(idx.notes) do names[#names + 1] = f end
  table.sort(names)
  for _, f in ipairs(names) do
    local n = idx.notes[f]
    if n.title == 'AI向けマニュアル' or n.title == 'AI manual' then
      out[#out + 1] = '# 利用者の AI向けマニュアル（' .. f .. '）\n\n' .. table.concat(self.fs.read(self.vault .. '/' .. f) or {}, '\n')
    end
  end
  local pol = self.policy and self.policy() or {}
  if pol.custom and pol.custom:match('%S') then
    out[#out + 1] = '# 利用者のカスタム指示（上の組み込みの決まりより優先する。ただし、許されていない道具が断られることは変わらない）\n\n' .. pol.custom
  end
  return table.concat(out, '\n\n')
end

function M:manual_version(text)
  return self.hash(text or self:manual_text()):sub(1, 10)
end

---------------------------------------------------------------------------
-- 道具
---------------------------------------------------------------------------
local function anchor_of(u) return u.level > 1 and u.name or nil end

-- 道具が指す場所の書き方。名前のあるブロックは「ファイル.md#名前」、名前のないブロックは「ファイル.md##3」（上から3番目）
local function ref(n, u)
  local a = anchor_of(u)
  if a then return n.file .. '#' .. rel.encode(a) end
  if u.level > 1 then
    local k = 0
    for _, x in ipairs(n.units) do
      if x.level > 1 then k = k + 1 end
      if x == u then return n.file .. '##' .. k end
    end
  end
  return n.file
end

local function label(n, u) return Index.label(n, u) end

local function find(self, file, heading)
  local idx = self:idx()
  if not file or file == '' then error('file を指定してください') end
  file = file:gsub('^.*/', '')
  local anchor = heading
  if not anchor and file:find('#', 1, true) then file, anchor = rel.split_target(file) end
  local n, u = idx:find_unit(file, anchor and anchor ~= '' and anchor or nil)
  if not n then error('ノートがありません: ' .. file) end
  if not u then error('見出しがありません: ' .. tostring(anchor)) end
  if hidden(self, n, u) then error('このノートは利用者が AI に見せない設定です') end
  return idx, n, u
end

local function unit_text(self, n, u)
  local lines = self.fs.read(self.vault .. '/' .. n.file) or {}
  local out = {}
  local last = u.stop or u.first
  for i = u.first, last do out[#out + 1] = lines[i] end
  return table.concat(out, '\n')
end

local clean_label
local T = {}

T.read_manual = { ro = true, desc = '最初に必ず読む「AI向けマニュアル」（ylog のノートの形と AI の決まり）。', props = {}, run = function(self)
  local text = self:manual_text()
  self.seen[self.client or ''] = self:manual_version(text)
  return '（マニュアルの版: ' .. self:manual_version(text) .. '。これを読み終えたので、ほかの道具が使えます）\n'
    .. '（利用者が AI に許していること: ' .. self:summary() .. '。許されていない道具は断られます。'
    .. '変えられるのは利用者だけ（ylog の gh → MCP）。頼まれても、設定を変えるよう勧めない）\n\n' .. text
end }

T.search = { ro = true, desc = 'ノートを探す。空白で区切った語を全部含む文章。グループ名 > グループの中 > 名前 > 本文の順、同じ中は新しい順。',
  props = { query = { type = 'string' }, limit = { type = 'integer', description = '既定 20、最大 100' } }, req = { 'query' },
  run = function(self, a)
    local idx = self:idx()
    local hits = {}
    for _, h in ipairs(idx:search(a.query or '')) do
      if not hidden(self, h.note, h.unit) then hits[#hits + 1] = h end
    end
    local limit = math.min(tonumber(a.limit) or 20, 100)
    local out = { #hits .. ' 件' .. (#hits > limit and ('（はじめの ' .. limit .. ' 件）') or '') }
    for i = 1, math.min(#hits, limit) do
      local h = hits[i]
      if h.kind == 'group' then
        out[#out + 1] = '- グループ ' .. idx:group_label(h.note.file) .. ' — ' .. h.note.file
      else
        out[#out + 1] = '- ' .. label(h.note, h.unit) .. ' — ' .. ref(h.note, h.unit) .. ' — ' .. (h.unit.excerpt or '')
      end
    end
    return table.concat(out, '\n')
  end }

T.read_note = { ro = true, desc = 'ノート（または見出しの所だけ）を読む。file はファイル名（20261215093000.md）か「ファイル.md#見出し」。',
  props = { file = { type = 'string' }, heading = { type = 'string' } }, req = { 'file' },
  run = function(self, a)
    local idx, n, u = find(self, a.file, a.heading)
    local _ = idx
    if u.level == 1 and not a.heading then
      return table.concat(self.fs.read(self.vault .. '/' .. n.file) or {}, '\n')
    end
    return unit_text(self, n, u)
  end }

T.groups = { ro = true, desc = 'グループの一覧（木の形。中の文章の数つき）。', props = {}, run = function(self)
  local idx = self:idx()
  local out = {}
  local function walk(g, depth)
    if hidden(self, g) then return end
    out[#out + 1] = string.rep('  ', depth) .. '- ' .. g.title .. '（' .. #idx:members(g.file) .. '）' .. (#idx:members(g.file) >= M.BIG_GROUP and '【増えています。分けるか利用者に聞く】' or '') .. '— ' .. g.file
    for _, s in ipairs(idx:subgroups(g.file)) do walk(s, depth + 1) end
  end
  for _, g in ipairs(idx:top_groups()) do walk(g, 0) end
  if #out == 0 then return '（グループはまだありません）' end
  return table.concat(out, '\n')
end }

T.unorganized = { ro = true, desc = '利用者が「整理して」と言った時に使う。タグ・リプライが付いていない、手書きのブロック（日記の ## / ###）を新しい順に返す。各ブロックの本文・直前のブロック・上の日の続きを見て、タグ（add_tag）・リプライ（reply_to / 本文の続きなら）・リンク（add_link）を付ける。付けたら ai_changes の形で「付けたタグ / 他候補 / これでいいですか？」とまとめて聞く。修正がなければ OK で確定。',
  props = { limit = { type = 'number', description = '最大の件数（既定20）' } }, run = function(self, a)
    local idx = self:idx()
    local limit = tonumber(a.limit) or 20
    local list = {}
    for f, n in pairs(idx.notes) do
      if n.kind == 'diary' and not hidden(self, n) then
        for i, u in ipairs(n.units) do
          if u.level > 1 and u.line then
            local done = false
            for _, r in ipairs(u.rels or {}) do
              if r.kind == 'tag' or r.kind == 'reply' or r.kind == 'notag' then done = true end
            end
            if not done and ((u.search or ''):match('%S') or u.name) and not hidden(self, n, u) then
              list[#list + 1] = { n = n, u = u, prev = n.units[i - 1], key = Index.time_key(n) .. string.format('%06d', u.first or 0) }
            end
          end
        end
      end
    end
    table.sort(list, function(x, y) return x.key > y.key end)
    if #list == 0 then return '整理されていない手書きのブロックはありません' end
    local out = { '整理されていないブロック（' .. #list .. '件。新しい順に ' .. math.min(#list, limit) .. '件）。各ブロックにタグ・リプライ・リンクを考え、まとめて「これでいいですか？」と聞いてください。' }
    for i = 1, math.min(#list, limit) do
      local x = list[i]
      out[#out + 1] = ''
      out[#out + 1] = '- ' .. ref(x.n, x.u) .. '（' .. (x.n.date or x.n.title) .. '）'
      local txt = (x.u.search or ''):gsub('%s+', ' ')
      local chars, k = {}, 0
      for ch in txt:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
        k = k + 1
        if k > 200 then chars[#chars + 1] = '…'; break end
        chars[#chars + 1] = ch
      end
      txt = table.concat(chars)
      out[#out + 1] = '    ' .. txt
      if x.prev and x.prev.level > 1 then out[#out + 1] = '    直前: ' .. ref(x.n, x.prev) end
    end
    return table.concat(out, '\n')
  end }

T.big_groups = { ro = true, desc = '文章が増えているグループ（' .. M.BIG_GROUP .. '件以上）と、その中の文章。見つけたら、分け方の案を作って利用者に見せ、「これでいい？」と聞く。修正がなければ、承認として split_group で分ける。',
  props = {}, run = function(self)
    local idx = self:idx()
    local out = {}
    for _, g in ipairs(idx:groups()) do
      local ms = idx:members(g.file)
      if #ms >= M.BIG_GROUP and not hidden(self, g) then
        out[#out + 1] = '- ' .. idx:group_label(g.file) .. '（' .. #ms .. '件）— ' .. g.file
        for _, m in ipairs(ms) do
          if not hidden(self, m.note, m.unit) then out[#out + 1] = '    ' .. label(m.note, m.unit) .. ' — ' .. ref(m.note, m.unit) end
        end
      end
    end
    if #out == 0 then return '増えているグループはありません' end
    table.insert(out, 1, '増えているグループ（分けるか、利用者に聞いてください。案を見せて「これでいい？」。修正がなければ OK と言われたものとして、split_group で分けます）:')
    return table.concat(out, '\n')
  end }

T.split_group = { cat = 'organize', desc = '増えたグループを、小グループに分ける。parts は [{name, items:[ファイル.md#見出し,…]}]。小グループは group の中に作り（無ければ）、items のタグを、group から小グループへ付け替える（AI の印が付く）。利用者が分け方の案に OK と言った後だけ。',
  props = { group = { type = 'string' }, parts = { type = 'array', items = { type = 'object', properties = { name = { type = 'string' }, items = { type = 'array', items = { type = 'string' } } } } } },
  req = { 'group', 'parts' }, run = function(self, a)
    local idx = self:idx()
    local g = idx.notes[a.group]
    if not g then for _, x in ipairs(idx:groups()) do if idx.norm(x.title) == idx.norm(a.group) then g = x end end end
    if not g or g.kind ~= 'group' then error('グループがありません: ' .. tostring(a.group)) end
    if hidden(self, g) then error('このグループは利用者が AI に見せない設定です') end
    if g.organize then error('整理グループは分けられません') end
    local made, moved = 0, 0
    for _, part in ipairs(type(a.parts) == 'table' and a.parts or {}) do
      local name = clean_label(part.name, nil)
      if not name or name:find('/', 1, true) then error('小グループの名前が使えません') end
      local sub = idx:find_group(name)
      if not sub then
        local t = self.now and self.now() or os.time()
        local gf
        while true do
          gf = os.date('%Y%m%d%H%M%S', t) .. '.md'
          if not self.fs.exists(self.vault .. '/' .. gf) then break end
          t = t + 1
        end
        local gl = { '---', 'type: group', '---', '# ' .. name, rel.format_line({ kind = 'tag', text = g.title, file = g.file }) }
        self.fs.write(self.vault .. '/' .. gf, gl)
        self.index:update(gf, gl)
        idx = self:idx()
        sub = gf
        made = made + 1
      end
      local sn = idx.notes[sub]
      for _, r in ipairs(type(part.items) == 'table' and part.items or {}) do
        local _, n, u = find(self, r)
        local path = self.vault .. '/' .. n.file
        local before = self.fs.read(path) or {}
        local after = before
        local rels = rel.rels_at(before, u.line)
        local replaced = false
        for i = #rels, 1, -1 do
          if rels[i].kind == 'tag' and rels[i].file == g.file then
            after = rel.remove_line(after, rels[i].line)
            replaced = true
          end
        end
        if replaced then
          after = rel.add(after, u.line, { kind = 'tag', text = sn.title, file = sub, ai = true })
          self:cas_write(n.file, before, after)
          moved = moved + 1
        end
      end
    end
    return '小グループ ' .. made .. ' 個を作り、文章 ' .. moved .. ' 件を付け替えました（AI の印つき。ai_changes で確認してください）'
  end }

T.members = { ro = true, desc = 'グループの中の文章（書いた順）。group はグループのファイル名か、グループの名前。',
  props = { group = { type = 'string' } }, req = { 'group' }, run = function(self, a)
    local idx = self:idx()
    local g = idx.notes[a.group]
    if not g then
      for _, x in ipairs(idx:groups()) do
        if idx.norm(x.title) == idx.norm(a.group) then g = x end
      end
    end
    if not g or g.kind ~= 'group' then error('グループがありません: ' .. tostring(a.group)) end
    if hidden(self, g) then error('このグループは利用者が AI に見せない設定です') end
    local out = { idx:group_label(g.file) }
    for _, s in ipairs(idx:subgroups(g.file)) do out[#out + 1] = '- グループ ' .. s.title .. ' — ' .. s.file end
    for _, m in ipairs(idx:members(g.file)) do
      if not hidden(self, m.note, m.unit) then out[#out + 1] = '- ' .. label(m.note, m.unit) .. ' — ' .. ref(m.note, m.unit) .. ' — ' .. (m.unit.excerpt or '') end
    end
    return table.concat(out, '\n')
  end }

T.related = { ro = true, desc = 'ある文章のつながり: リプライ元・所属するグループ・中のリンク・バックリンク（どこから指されているか）。',
  props = { file = { type = 'string' }, heading = { type = 'string' } }, req = { 'file' }, run = function(self, a)
    local idx, n, u = find(self, a.file, a.heading)
    local out = { label(n, u) .. ' — ' .. ref(n, u) }
    for _, r in ipairs(u.rels) do
      if r.kind == 'reply' then out[#out + 1] = '- リプライ元: ' .. r.text .. ' — ' .. rel.target(r.file, r.anchor)
      elseif r.kind == 'tag' then out[#out + 1] = '- グループ: ' .. r.text .. ' — ' .. r.file
      elseif r.kind == 'notag' then out[#out + 1] = '- 分類不要' end
    end
    for _, l in ipairs(u.links) do out[#out + 1] = '- リンク: ' .. (l.text or '') .. ' — ' .. rel.target(l.file, l.anchor) end
    for _, b in ipairs(idx:backlinks(n.file, anchor_of(u))) do
      out[#out + 1] = '- ' .. (b.kind == 'reply' and 'リプライ' or 'バックリンク') .. ': ' .. label(b.note, b.unit) .. ' — ' .. ref(b.note, b.unit)
    end
    return table.concat(out, '\n')
  end }

T.thread = { ro = true, desc = 'リプライでつながった文章の連なり（上にも下にも、分岐も）を、日をまたいで時間の順に。中身つき。',
  props = { file = { type = 'string' }, heading = { type = 'string' } }, req = { 'file' }, run = function(self, a)
    local idx, n, u = find(self, a.file, a.heading)
    local out = {}
    for _, h in ipairs(thread.collect(idx, { note = n, unit = u })) do
      if not hidden(self, h.note, h.unit) then
      out[#out + 1] = '=== ' .. label(h.note, h.unit) .. ' — ' .. ref(h.note, h.unit)
      out[#out + 1] = unit_text(self, h.note, h.unit)
      end
    end
    return table.concat(out, '\n')
  end }

-- 書く道具 ------------------------------------------------------------------
local function check_text(text)
  if not text or not text:match('%S') then error('text が空です') end
  for l in (text .. '\n'):gmatch('(.-)\n') do
    if rel.parse_line(l) or l:match('^%s*tag%s*:') or l:match('^%s*reply%s*:') then error('関係の行（reply: / tag:）は書けません') end
    if l:match('^%-%-%-%s*$') then error('--- の行は書けません（YAML と区別がつかなくなるため）') end
    if l:match('^#%s') then error('# の題の行は書けません') end
  end
end

--- 中身が読んだ時のままなら書く（読んだ時と違えば断る）
function M:cas_write(file, before, after)
  local path = self.vault .. '/' .. file
  local now = self.fs.read(path) or {}
  if self.hash(table.concat(now, '\n')) ~= self.hash(table.concat(before, '\n')) then
    error('中身が変わっていました（利用者が書いているところかもしれません）。読み直してから、もう一度やってください')
  end
  self.fs.write(path, after)
  self.index:update(file, after)
end

local function today_diary(self)
  local d = self.today()
  local file = journal.ensure(self.fs, self.vault, d, self.now and self.now() or nil)
  return file, d
end

local function append_block(lines, block, titled)
  local out = {}
  for _, l in ipairs(lines) do out[#out + 1] = l end
  while #out > 0 and not out[#out]:match('%S') do out[#out] = nil end
  local doc = parse.parse(out)
  local has_body = false
  local from = doc.title and doc.title.line + 1 or 1
  for i = from, #out do if out[i]:match('%S') then has_body = true end end
  out[#out + 1] = ''
  if has_body and not titled then out[#out + 1] = '##'; out[#out + 1] = '' end
  if titled and has_body then out[#out + 1] = '' end
  for _, l in ipairs(block) do out[#out + 1] = l end
  out[#out + 1] = ''
  return out
end

--- 書いた行が、頼まれた文章と「改行と空白以外は1文字も違わない」ことを確かめる（違えば止める）
local function same_chars(text, lines)
  local a = (text or ''):gsub('%s', '')
  local b = table.concat(lines, ''):gsub('%s', '')
  if a ~= b then error('書き込もうとした文章が、頼まれた文章と違っています（改行・空白以外が変わるため、書きません）') end
end

local function split(text)
  local out = {}
  for l in (text:gsub('\n+$', '') .. '\n'):gmatch('(.-)\n') do out[#out + 1] = l end
  return out
end

T.journal = { cat = 'append', desc = '今日の日記の最後に、新しいブロック（##）として書き足す。利用者が「これ入れといて」「これだけ入れといて」と頼んだ時だけ。頼まれた文章だけを入れ、言い換えない・足さない（資料のリンクなども付けない）。その文章が過去の文章の続きなら reply_to に指す（リプライの行が付く。AI の印つき・確認の一覧に出る）。続きかどうか迷う時は聞く。',
  props = { text = { type = 'string' }, title = { type = 'string', description = 'ブロックの見出し。必ず付ける。内容の主張を一言で表す（例「無駄を減らすことが洗練になる」）。話の主題で付け、途中の余談・ylog や MCP の仕組みの話は題にしない' }, reply_to = { type = 'string', description = '続きの相手（ファイル.md#見出し）。続きの時だけ' } }, req = { 'text', 'title' }, run = function(self, a)
    check_text(a.text)
    local jt = clean_label(a.title, nil)
    local file, d = today_diary(self)
    local before = self.fs.read(self.vault .. '/' .. file) or {}
    same_chars(a.text, split(a.text))
    local block = split(a.text)
    if a.reply_to and a.reply_to ~= '' then
      local _, rn, ru = find(self, a.reply_to)
      table.insert(block, 1, rel.format_line({ kind = 'reply', text = anchor_of(ru) or rn.title, file = rn.file, anchor = anchor_of(ru), ai = true }))
      -- リプライは見出しの下に置く
      local after = append_block(before, {})
      while #after > 0 and not after[#after]:match('%S') do after[#after] = nil end
      if after[#after] ~= '##' then after[#after + 1] = ''; after[#after + 1] = jt and ('## ' .. jt) or '##' end
      for _, l in ipairs(block) do after[#after + 1] = l end
      after[#after + 1] = ''
      self:cas_write(file, before, after)
      return d .. ' の日記（' .. file .. '）に、「' .. (anchor_of(ru) or rn.title) .. '」の続きとして書き足しました'
    end
    if jt then table.insert(block, 1, '## ' .. jt) end
    self:cas_write(file, before, append_block(before, block, jt and true or false))
    return d .. ' の日記（' .. file .. '）に書き足しました'
  end }

T.new_note = { cat = 'append', desc = '日記とは別の新しいノートを作る（gn と同じ）。利用者が明示的に頼んだ時だけ。言い換えない。',
  props = { title = { type = 'string' }, text = { type = 'string' } }, req = { 'title', 'text' }, run = function(self, a)
    check_text(a.text)
    local title = (a.title or ''):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
    if title == '' then error('title が空です') end
    local t = self.now and self.now() or os.time()
    local file
    while true do
      file = os.date('%Y%m%d%H%M%S', t) .. '.md'
      if not self.fs.exists(self.vault .. '/' .. file) then break end
      t = t + 1
    end
    local lines = { '---', 'by: ai', '---', '# ' .. title, '' }
    for _, l in ipairs(split(a.text)) do lines[#lines + 1] = l end
    lines[#lines + 1] = ''
    self.fs.write(self.vault .. '/' .. file, lines)
    self.index:update(file, lines)
    return '新しいノート「' .. title .. '」（' .. file .. '）を作りました'
  end }

-- AI チャットの資料のノート（K-1〜K-6）-------------------------------------
function clean_label(x, fallback)
  x = (x or ''):gsub('[%c]', ' '):gsub('[%[%]|]', ''):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
  return x ~= '' and x or fallback
end

--- 先頭の n 文字（文字の途中で切らない）
local function first_chars(text, n)
  local out, k = {}, 0
  for ch in (text:match('^[^\n]*') or ''):gmatch('[%z\1-\127\194-\244][\128-\191]*') do
    k = k + 1
    if k > n then break end
    out[#out + 1] = ch
  end
  return table.concat(out)
end

local function chat_notes(self)
  local out = {}
  for f, n in pairs(self:idx().notes) do
    if n.chat then out[#out + 1] = n end
  end
  table.sort(out, function(a, b) return (a.chat_at or a.file) > (b.chat_at or b.file) end)
  return out
end

T.append_chat = { cat = 'chat', desc = 'AI が出した資料（調べたこと・長い答え・まとめ）と会話を記録する。資料のノートに話者つきの小ブロック（### 話者: 題）で追記し、同時に日記の一番下に「## AI がつけた題 / 資料へのリンク」の普通のブロックを作る。どちらも、利用者が頼んだ時だけ記録する（AI の資料は「資料にして」、利用者の言葉は「書いといて」）。項目だけを渡す（見出しは ylog が作る）。同じチャットは同じノートに続け、日記のブロックにも追記する。',
  props = { ai = { type = 'string', description = 'AI の名前（話者）' }, role = { type = 'string', description = "'ai' か 'user'（user は利用者が頼んだ時だけ）" },
    text = { type = 'string' }, title = { type = 'string', description = '小ブロックの題（質問ごと・要点ごと）' },
    note = { type = 'string', description = '続けるノートのファイル名（省くと、このチャットで作ったノート）' },
    new = { type = 'boolean', description = '新しいチャットのノートを作る' },
    reply_to = { type = 'string', description = '返事の相手（ファイル.md#見出し）。省ける' },
    journal_title = { type = 'string', description = '日記の ## の見出し。チャット全体の主題を、主張を表す一言で（途中の余談・ylog や MCP の仕組みの話は題にしない）。必ず付ける' },
    entries = { type = 'array', description = '会話をまとめて渡す（1回で全部追記）: [{role, text, title}]', items = { type = 'object', properties = { role = { type = 'string' }, text = { type = 'string' }, title = { type = 'string' } } } } },
  req = { 'ai' }, run = function(self, a)
    -- まとめて渡せる（efficient）: entries = [{ role, text, title }, …]。1回の呼び出しで、チャットの全部を順に追記する
    if type(a.entries) == 'table' and #a.entries > 0 then
      local outs, note = {}, a.note
      for i, e in ipairs(a.entries) do
        local r = T.append_chat.run(self, { ai = a.ai, role = e.role, text = e.text, title = e.title, journal_title = a.journal_title, note = note, new = (i == 1 and a.new) or nil, reply_to = (i == 1) and a.reply_to or nil })
        note = note or self.chats[self.client or '']
        outs[#outs + 1] = r
      end
      return table.concat(outs, '\n')
    end
    check_text(a.text)
    if a.role ~= 'ai' and a.role ~= 'user' then error("role は 'ai' か 'user' です") end
    local who = a.role == 'user' and '自分' or clean_label(a.ai, 'AI')
    local title = clean_label(a.title, nil) or clean_label(first_chars(a.text, 20), '発言')
    local jtitle = clean_label(a.journal_title, nil) or title
    self.chats = self.chats or {}
    local file = a.note and a.note:gsub('^.*/', '') or nil
    if file then
      local n = self:idx().notes[file]
      if not n or not n.chat then error('AI チャットの資料のノートではありません: ' .. file) end
      if hidden(self, n) then error('このノートは利用者が AI に見せない設定です') end
    elseif not a.new and self.chats[self.client or ''] then
      file = self.chats[self.client or '']
    elseif not a.new then
      local list = chat_notes(self)
      if #list > 0 then
        local out = { 'このチャットで作ったノートを覚えていません。直近の AI チャットは次のとおりです。利用者に「このノートの続きですか」と確かめて、続きなら note にファイル名を渡して、もう一度呼んでください。続きでなければ new=true で呼んでください。' }
        for i, n in ipairs(list) do
          if i > 5 then break end
          out[#out + 1] = '- ' .. n.file .. '（' .. n.title .. '）'
        end
        error(table.concat(out, '\n'))
      end
    end
    local block = { '### ' .. who .. ': ' .. title }
    if a.reply_to and a.reply_to ~= '' then
      local _, rn, ru = find(self, a.reply_to)
      block[#block + 1] = rel.format_line({ kind = 'reply', text = anchor_of(ru) or rn.title, file = rn.file, anchor = anchor_of(ru) })
    end
    local body = split(a.text)
    same_chars(a.text, body)
    for _, l in ipairs(body) do block[#block + 1] = l end
    local created
    if not file then
      local t = self.now and self.now() or os.time()
      while true do
        file = os.date('%Y%m%d%H%M%S', t) .. '.md'
        if not self.fs.exists(self.vault .. '/' .. file) then break end
        t = t + 1
      end
      local when = os.date('%Y-%m-%d %H:%M:%S', t)
      local lines = { '---', 'by: ai', 'chat: ' .. clean_label(a.ai, 'AI'), 'chat_at: ' .. when, '---', '# ' .. clean_label(a.title, 'AI チャット') .. ' ' .. os.date('%Y-%m-%d', t), '' }
      self.fs.write(self.vault .. '/' .. file, lines)
      self.index:update(file, lines)
      created = true
    end
    local before = self.fs.read(self.vault .. '/' .. file) or {}
    local after = {}
    for _, l in ipairs(before) do after[#after + 1] = l end
    while #after > 0 and not after[#after]:match('%S') do after[#after] = nil end
    after[#after + 1] = ''
    for _, l in ipairs(block) do after[#after + 1] = l end
    after[#after + 1] = ''
    self:cas_write(file, before, after)
    self.chats[self.client or ''] = file
    -- 日記の最後に、普通のブロックとして入れる（資料のグループは作らない）:
    --   ## AI がつけた題 / 資料へのリンク / 利用者が「書いて」と言った言葉だけ
    self.chat_heads = self.chat_heads or {}
    local jfile, d = today_diary(self)
    local jb = self.fs.read(self.vault .. '/' .. jfile) or {}
    local note = self:idx().notes[file]
    local jblock
    if created or not self.chat_heads[file] then
      self.chat_heads[file] = jtitle
      jblock = { '## ' .. jtitle, '', '[' .. (note and note.title or title) .. '](' .. file .. ')' }
      if a.role == 'user' then for _, l in ipairs(body) do jblock[#jblock + 1] = l end end
    elseif a.role == 'user' then
      -- 続きは新しい ## にして、元の ## へのリプライでつなぐ
      jblock = { '## ' .. title, rel.format_line({ kind = 'reply', text = self.chat_heads[file], file = jfile, anchor = self.chat_heads[file], ai = true }) }
      for _, l in ipairs(body) do jblock[#jblock + 1] = l end
    end
    if jblock then
      local ja = {}
      for _, l in ipairs(jb) do ja[#ja + 1] = l end
      while #ja > 0 and not ja[#ja]:match('%S') do ja[#ja] = nil end
      ja[#ja + 1] = ''
      for _, l in ipairs(jblock) do ja[#ja + 1] = l end
      ja[#ja + 1] = ''
      self:cas_write(jfile, jb, ja)
    end
    return (created and '新しいチャットの資料のノート（' or '資料のノート（') .. file .. '）に、「' .. who .. ': ' .. title .. '」を追記しました'
  end }

T.write_manual = { cat = 'chat', desc = '利用者の「AI向けマニュアル」のノート（無ければ作る）の本文を、丸ごと置き換える。利用者が頼んだ時だけ。AI が書いてよい唯一の例外（ほかの文章は書き換えない）。変えたら read_manual を読み直す。',
  props = { text = { type = 'string' } }, req = { 'text' }, run = function(self, a)
    if not a.text or not a.text:match('%S') then error('text が空です') end
    for l in (a.text .. '\n'):gmatch('(.-)\n') do
      if l:match('^%-%-%-%s*$') or l:match('^#%s') then error('--- の行と # の題の行は書けません') end
    end
    local file
    for f, n in pairs(self:idx().notes) do
      if n.title == 'AI向けマニュアル' then file = f end
    end
    if not file then
      local t = self.now and self.now() or os.time()
      while true do
        file = os.date('%Y%m%d%H%M%S', t) .. '.md'
        if not self.fs.exists(self.vault .. '/' .. file) then break end
        t = t + 1
      end
      local lines = { '---', 'by: ai', '---', '# AI向けマニュアル', '' }
      self.fs.write(self.vault .. '/' .. file, lines)
      self.index:update(file, lines)
    end
    local before = self.fs.read(self.vault .. '/' .. file) or {}
    local after, keep = {}, 0
    for i, l in ipairs(before) do
      after[#after + 1] = l
      if l:match('^#%s') then keep = i; break end
    end
    if keep == 0 then error('題の行が見つかりません') end
    after[#after + 1] = ''
    for _, l in ipairs(split(a.text)) do after[#after + 1] = l end
    after[#after + 1] = ''
    self:cas_write(file, before, after)
    return 'AI向けマニュアル（' .. file .. '）を書き換えました。read_manual を読み直してください'
  end }

-- AI が作ったリンク・タグ・リプライの印（~ai）の確認（L-3）---------------------
local function ai_marks(self)
  local out = {}
  local names = {}
  for f in pairs(self:idx().notes) do names[#names + 1] = f end
  table.sort(names)
  for _, f in ipairs(names) do
    local lines = self.fs.read(self.vault .. '/' .. f) or {}
    local n = self.index.notes[f]
    for i, l in ipairs(lines) do
      local r = rel.parse_line(l)
      if r and r.ai then
        local u
        for _, x in ipairs(n and n.units or {}) do if x.line and x.line < i then u = x end end
        out[#out + 1] = { file = f, line = i, kind = r.kind, target = r.text, gfile = r.file, unit_line = u and u.line, text = u and ((u.name or '') .. '\n' .. (u.search or '')) or '', unit = u and (u.name or n.title) or (n and n.title) or f }
      end
    end
  end
  return out
end

--- タグの他候補: 付けたグループの親・兄弟のグループと、文章の名前・本文に名前が出てくるグループ（付けたものと、すでに入っているものは除く）
local function tag_alternatives(self, m)
  local idx = self:idx()
  local g = idx.notes[m.gfile]
  local n = idx.notes[m.file]
  local taken = {}
  for _, u in ipairs(n and n.units or {}) do
    if u.line == m.unit_line then for _, r in ipairs(u.rels or {}) do if r.kind == 'tag' then taken[r.file] = true end end end
  end
  local out, seen = {}, {}
  local function add(file)
    local x = idx.notes[file]
    if x and x.kind == 'group' and not taken[file] and not seen[file] and not hidden(self, x) then
      seen[file] = true
      out[#out + 1] = idx:group_label(file)
    end
  end
  for _, p in ipairs(g and g.parents or {}) do
    add(p)
    for _, sib in ipairs(idx:subgroups(p)) do add(sib.file) end
  end
  local text = m.text or ''
  for _, x in ipairs(idx:groups()) do
    if #out >= 3 then break end
    if x.title ~= '' and text:find(x.title, 1, true) then add(x.file) end
  end
  while #out > 3 do out[#out] = nil end
  return out
end

T.ai_changes = { ro = true, desc = 'AI が作ったタグ・リプライの確認用のまとめ（番号つき・種類ごとの数つき・タグには「他候補」つき）。作業の最後に利用者にそのまま見せて「これでいいですか？」と聞く。',
  props = {}, run = function(self)
    local list = ai_marks(self)
    if #list == 0 then return 'AI が作って、まだ確認されていない変更はありません' end
    local count = {}
    for _, m in ipairs(list) do count[m.kind] = (count[m.kind] or 0) + 1 end
    local names = { tag = 'タグ', reply = 'リプライ', link = 'リンク' }
    local parts = {}
    for _, k in ipairs({ 'tag', 'reply', 'link' }) do if count[k] then parts[#parts + 1] = names[k] .. count[k] end end
    local out = { table.concat(parts, '・') .. '。これでいいですか？（直すものは番号で。問題なければそのまま OK で、confirm_ai_changes を undo なしで呼ぶ）' }
    for i, m in ipairs(list) do
      if m.kind == 'tag' then
        out[#out + 1] = i .. '. 「' .. m.unit .. '」に、タグ「' .. m.target .. '」を付けました（' .. m.file .. '）'
        local alts = tag_alternatives(self, m)
        if #alts > 0 then out[#out + 1] = '   他候補: ' .. table.concat(alts, '、') end
      elseif m.kind == 'link' then
        out[#out + 1] = i .. '. 「' .. m.unit .. '」に、「' .. m.target .. '」へのリンクを付けました（' .. m.file .. '）'
      else
        out[#out + 1] = i .. '. 「' .. m.unit .. '」を、「' .. m.target .. '」へのリプライにしました（' .. m.file .. '）'
      end
    end
    return table.concat(out, '\n')
  end }

T.add_link = { cat = 'relate', desc = '続きではないが、文脈のある過去の文章へのリンク（link の行。AI の印つき）を、今日の日記の最後のブロックに足す。「前に話した〜」と言った時や、文脈に頼った文章の時。続きなら、リンクでなくリプライ（reply / journal の reply_to）。どの文章かが分からなければ、先に search で探して、利用者に確かめる。',
  props = { file = { type = 'string' }, heading = { type = 'string' } }, req = { 'file' },
  run = function(self, a)
    local _, n, u = find(self, a.file, a.heading)
    local name = anchor_of(u) or n.title
    local file, d = today_diary(self)
    local before = self.fs.read(self.vault .. '/' .. file) or {}
    local doc = parse.parse(before)
    local last
    for l, h in pairs(doc.headings) do if h.level == 2 and (not last or l > last) then last = l end end
    if not last then error('今日の日記にブロック（##）がありません。先に書いてから') end
    local after = rel.add(before, last, { kind = 'link', text = name, file = n.file, anchor = anchor_of(u), ai = true })
    self:cas_write(file, before, after)
    return d .. ' の日記の最後のブロックに、「' .. name .. '」へのリンクを足しました'
  end }

T.confirm_ai_changes = { cat = 'organize', desc = 'ai_changes の確認を済ませる。undo に番号を渡すとその変更を取り消し（行を消す）、残りは印を外して確定する。利用者が確認してから。',
  props = { undo = { type = 'array', items = { type = 'integer' } } }, run = function(self, a)
    local list = ai_marks(self)
    local undo = {}
    for _, k in ipairs(type(a.undo) == 'table' and a.undo or {}) do undo[k] = true end
    local by_file = {}
    for i, m in ipairs(list) do
      by_file[m.file] = by_file[m.file] or {}
      table.insert(by_file[m.file], { line = m.line, undo = undo[i] })
    end
    local removed, kept = 0, 0
    for f, items in pairs(by_file) do
      local before = self.fs.read(self.vault .. '/' .. f) or {}
      local after = {}
      local drop = {}
      local keep = {}
      for _, it in ipairs(items) do if it.undo then drop[it.line] = true else keep[it.line] = true end end
      for i, l in ipairs(before) do
        if drop[i] then removed = removed + 1
        elseif keep[i] then
          local r = rel.parse_line(l)
          r.ai = nil
          after[#after + 1] = rel.format_line(r)
          kept = kept + 1
        else after[#after + 1] = l end
      end
      self:cas_write(f, before, after)
    end
    return '確認しました（取り消し ' .. removed .. '・確定 ' .. kept .. '）'
  end }

T.set_custom_instructions = { cat = 'rewrite', desc = '利用者のカスタム指示を置き換える（空文字で消す）。利用者が頼んだ時だけ。今の内容は read_manual に出ている。変えたら、マニュアルを読み直す。',
  props = { text = { type = 'string' } }, req = { 'text' }, run = function(self, a)
    if not self.set_custom then error('この接続では変えられません') end
    if type(a.text) ~= 'string' then error('text がありません') end
    self.set_custom(a.text:match('%S') and a.text or nil)
    return a.text:match('%S') and 'カスタム指示を書き換えました' or 'カスタム指示を消しました'
  end }

T.reply = { cat = 'relate', desc = 'ある文章へのリプライ（続きの考え）を、今日の日記に書く。利用者が頼んだ時だけ。',
  props = { file = { type = 'string' }, heading = { type = 'string' }, text = { type = 'string' } }, req = { 'file', 'text' },
  run = function(self, a)
    check_text(a.text)
    local _, n, u = find(self, a.file, a.heading)
    local name = anchor_of(u) or n.title
    local line = rel.format_line({ kind = 'reply', text = name, file = n.file, anchor = anchor_of(u), ai = true })
    local file, d = today_diary(self)
    local before = self.fs.read(self.vault .. '/' .. file) or {}
    local block = { line }
    for _, l in ipairs(split(a.text)) do block[#block + 1] = l end
    -- 本文があってもなくても、リプライは見出しの下に置く
    local after = append_block(before, {})
    while #after > 0 and not after[#after]:match('%S') do after[#after] = nil end
    if after[#after] ~= '##' then after[#after + 1] = ''; after[#after + 1] = '##' end
    for _, l in ipairs(block) do after[#after + 1] = l end
    after[#after + 1] = ''
    self:cas_write(file, before, after)
    return d .. ' の日記（' .. file .. '）に、「' .. name .. '」へのリプライを書きました'
  end }

T.add_tag = { cat = 'organize', desc = 'ある文章を、グループに入れる（tag の行を足す。AI が作った印が付く）。利用者が頼んだ時だけ。グループが無ければ new_group=true で作れる（最初の1回は利用者の確認が要る）。',
  props = { file = { type = 'string' }, heading = { type = 'string' }, group = { type = 'string' }, new_group = { type = 'boolean' },
    items = { type = 'array', items = { type = 'string' }, description = 'まとめて入れる文章（ファイル.md#見出し）。file の代わりに使える' } }, req = { 'group' },
  run = function(self, a)
    -- まとめて: items の1つずつを入れる（グループは最初の1つで用意し、あとは同じものを使う）
    if type(a.items) == 'table' and #a.items > 0 then
      local outs, group = {}, a.group
      for _, r in ipairs(a.items) do
        outs[#outs + 1] = T.add_tag.run(self, { file = r, group = group, new_group = a.new_group })
      end
      return table.concat(outs, '\n')
    end
    if not a.file then error('file か items を指定してください') end
    local idx, n, u = find(self, a.file, a.heading)
    local g = idx.notes[a.group]
    if not g then
      for _, x in ipairs(idx:groups()) do if idx.norm(x.title) == idx.norm(a.group) then g = x end end
    end
    if (not g or g.kind ~= 'group') and a.new_group == true then
      local name = clean_label(a.group, nil)
      if not name or name:find('/', 1, true) then error('グループの名前が使えません') end
      -- 新しいグループは、最初の1回だけ利用者に確認する（確認できない接続では作らない）
      if not self.group_ok then
        if not (self.ask and self.ask('add_tag（新しいグループ「' .. name .. '」を作る）', a, self.origin or 'local')) then
          error('新しいグループの作成は、利用者が許可しませんでした（今あるグループに入れるか、利用者に伝えてください）')
        end
        self.group_ok = true
      end
      local t = self.now and self.now() or os.time()
      local gf
      while true do
        gf = os.date('%Y%m%d%H%M%S', t) .. '.md'
        if not self.fs.exists(self.vault .. '/' .. gf) then break end
        t = t + 1
      end
      local gl = { '---', 'type: group', '---', '# ' .. name }
      self.fs.write(self.vault .. '/' .. gf, gl)
      self.index:update(gf, gl)
      idx = self:idx()
      g = idx.notes[gf]
    end
    if not g or g.kind ~= 'group' then error('グループがありません: ' .. tostring(a.group) .. '（作るなら new_group=true）') end
    if n.kind == 'group' then error('グループの親は AI には決められません（利用者がします）') end
    if not u.line then error('見出しの無い所にはタグを付けられません') end
    for _, r in ipairs(u.rels) do if r.kind == 'tag' and r.file == g.file then return 'もう入っています' end end
    local path = self.vault .. '/' .. n.file
    local before = self.fs.read(path) or {}
    local after = rel.add(before, u.line, { kind = 'tag', text = g.title, file = g.file, ai = true })
    self:cas_write(n.file, before, after)
    return '「' .. label(n, u) .. '」を ' .. g.title .. ' に入れました'
  end }

T.rewrite = { cat = 'rewrite', desc = 'ある見出しの下の文章（その見出しのブロックだけ）を、新しい文章に置き換える。利用者のノートも、利用者が明示的に頼んだ時だけ（改行だけの直しも含む）。見出し・関係の行（reply:/tag:）・ほかのブロックは変わらない。',
  props = { file = { type = 'string' }, heading = { type = 'string' }, text = { type = 'string', description = '新しい文章' },
    target = { type = 'string', description = '直す文章（そのブロックの中にそのまま1か所だけある文章）。省略するとブロックの本文ぜんぶ' } },
  req = { 'file', 'heading', 'text' },
  run = function(self, a)
    if not a.text then error('text がありません') end
    check_text(a.text)
    for l in (a.text .. '\n'):gmatch('(.-)\n') do
      if l:match('^#+%s*$') or l:match('^#+%s') then error('見出しの行は書けません（見出しは変えない）') end
    end
    local _, n, u = find(self, a.file, a.heading)
    if n.kind == 'group' then error('グループのノートは AI には書き換えられません（利用者がします）') end
    if not u.line then error('見出しの無い所は書き換えられません') end
    local path = self.vault .. '/' .. n.file
    local before = self.fs.read(path) or {}
    local first = u.line + 1
    while before[first] and rel.parse_line(before[first]) do first = first + 1 end
    local last = u.stop or u.line
    if a.target and a.target ~= '' then
      -- 指定した文章だけを置き換える（ほかの文章・行はそのまま）
      local body = table.concat(before, '\n', first, last)
      local s1, e1 = body:find(a.target, 1, true)
      if not s1 then error('指定した文章が、このブロックの中に見つかりません') end
      if body:find(a.target, e1 + 1, true) then error('指定した文章が2か所以上あります。もっと長く指定してください') end
      for l in (a.target .. '\n'):gmatch('(.-)\n') do
        if rel.parse_line(l) or l:match('^#+%s') then error('関係の行・見出しは書き換えの対象にできません') end
      end
      local nb = body:sub(1, s1 - 1) .. a.text .. body:sub(e1 + 1)
      local after = {}
      for i = 1, first - 1 do after[#after + 1] = before[i] end
      for _, l in ipairs(split(nb)) do after[#after + 1] = l end
      for i = last + 1, #before do after[#after + 1] = before[i] end
      self:cas_write(n.file, before, after)
      return '「' .. label(n, u) .. '」の指定した文章を書き換えました'
    end
    local after = {}
    for i = 1, first - 1 do after[#after + 1] = before[i] end
    after[#after + 1] = ''
    for _, l in ipairs(split(a.text)) do after[#after + 1] = l end
    after[#after + 1] = ''
    for i = last + 1, #before do after[#after + 1] = before[i] end
    self:cas_write(n.file, before, after)
    return '「' .. label(n, u) .. '」の文章を書き換えました'
  end }

T.delete_block = { cat = 'rewrite', desc = 'ある見出し（## / ###）のブロックを、まるごと消す（見出し・関係の行・本文）。名前のないブロックは「ファイル.md##3」（上から3番目）で指す。利用者が明示的に頼んだ時だけ。ノート自体・題・グループは消せない。変更前の版は自動バックアップに残る。',
  props = { file = { type = 'string' }, heading = { type = 'string' } }, req = { 'file', 'heading' },
  run = function(self, a)
    local _, n, u = find(self, a.file, a.heading)
    if n.kind == 'group' then error('グループのノートは AI には書き換えられません（利用者がします）') end
    if u.level < 2 or not u.line then error('ノートの題は消せません（## / ### のブロックだけ消せます）') end
    local path = self.vault .. '/' .. n.file
    local before = self.fs.read(path) or {}
    local last = u.stop or u.line
    -- 小ブロックを持つ ## は、その小ブロックごと
    if u.level == 2 then
      for _, x in ipairs(n.units) do
        if x.level == 3 and x.parent_line == u.line and (x.stop or x.line) > last then last = x.stop or x.line end
      end
    end
    local after = {}
    for i = 1, u.line - 1 do after[#after + 1] = before[i] end
    while #after > 0 and not after[#after]:match('%S') and not (before[last + 1] or ''):match('%S') do after[#after] = nil end
    for i = last + 1, #before do after[#after + 1] = before[i] end
    self:cas_write(n.file, before, after)
    return '「' .. label(n, u) .. '」のブロックを消しました'
  end }

M.TOOLS = T
M.ORDER = { 'read_manual', 'search', 'read_note', 'groups', 'members', 'related', 'thread', 'journal', 'new_note', 'add_link', 'unorganized', 'big_groups', 'split_group', 'ai_changes', 'confirm_ai_changes', 'append_chat', 'write_manual', 'reply', 'rewrite', 'delete_block', 'set_custom_instructions', 'add_tag' }

function M.tool_list()
  local out = {}
  for _, name in ipairs(M.ORDER) do
    local t = T[name]
    out[#out + 1] = {
      name = name,
      description = t.desc .. (t.cat and ('（利用者が「' .. M.cat_short(t.cat) .. '」を許している時だけ）') or ''),
      inputSchema = { type = 'object', properties = next(t.props) and t.props or nil, required = t.req },
      annotations = { readOnlyHint = t.ro == true, destructiveHint = false },
    }
  end
  return out
end

function M:allowed(name) return self:decide(name) == 'allow' end

--- 不正な UTF-8（文字の途中で切れたバイトなど）を U+FFFD に置き換える。AI の側が読めずに止まるのを防ぐ
function M.utf8_clean(str)
  local out, i, n = {}, 1, #str
  while i <= n do
    local c = str:byte(i)
    local len = (c < 0x80 and 1) or (c >= 0xC2 and c <= 0xDF and 2) or (c >= 0xE0 and c <= 0xEF and 3) or (c >= 0xF0 and c <= 0xF4 and 4) or 0
    local used = 1
    local ok = len > 0
    if len > 1 then
      for k = 1, len - 1 do
        local b = str:byte(i + k)
        if not b or b < 0x80 or b > 0xBF then ok = false; break end
        used = used + 1
      end
    end
    if ok then out[#out + 1] = str:sub(i, i + len - 1); i = i + len
    else out[#out + 1] = '\239\191\189'; i = i + used end
  end
  return table.concat(out)
end

local function text_result(s, err)
  s = M.utf8_clean(s)
  return { content = { { type = 'text', text = s } }, isError = err or nil }
end

--- JSON-RPC の1通（表にしたもの）を受け取って、返事（表）を返す。知らせ（id 無し）は nil
function M:rpc(msg, client)
  self.client = client or ''
  if type(msg) ~= 'table' or msg.id == nil then return nil end
  local m = msg.method
  local res
  if m == 'initialize' then
    res = { protocolVersion = (msg.params or {}).protocolVersion or '2025-06-18',
      capabilities = { tools = { listChanged = false } },
      serverInfo = { name = 'ylog', version = self.version or '1' }, instructions = M.INSTRUCTIONS }
  elseif m == 'ping' then
    res = self.empty and self.empty() or {}
  elseif m == 'tools/list' then
    res = { tools = M.tool_list() }
  elseif m == 'tools/call' then
    local p = msg.params or {}
    local t = T[p.name]
    if not t then return { jsonrpc = '2.0', id = msg.id, error = { code = -32602, message = '知らない道具: ' .. tostring(p.name) } } end
    if p.name ~= 'read_manual' and self.seen[self.client] ~= self:manual_version() then
      res = text_result('マニュアルを読んでいないか、読んだあとに更新されました。先に read_manual を呼んで内容を読み、その決まりに従って、もう一度この道具を呼んでください。', true)
    else
      local d = self:decide(p.name)
      local verdict = d
      if d == 'ask' then
        verdict = (self.ask and self.ask(p.name, p.arguments or {}, self.origin or 'local')) and 'allow' or 'deny-asked'
      end
      if verdict ~= 'allow' then
        res = text_result((verdict == 'deny-asked' and '利用者が許可しませんでした。' or '利用者の設定で許されていません（AI に許していること: ' .. self:summary() .. '）。')
          .. 'この操作はせず、何をしたかったかを利用者に伝えてください。', true)
        if self.log then self.log({ tool = p.name, origin = self.origin or 'local', result = verdict }) end
      else
        local ok, out = pcall(t.run, self, p.arguments or {})
        if self.log then self.log({ tool = p.name, origin = self.origin or 'local', result = ok and 'ok' or 'error', args = p.arguments, note = (not ok) and tostring(out):sub(1, 120) or nil }) end
        if ok then res = text_result(out)
        else res = text_result('できませんでした: ' .. tostring(out):gsub('^[^:]*:%d+: ', ''), true) end
      end
    end
  else
    return { jsonrpc = '2.0', id = msg.id, error = { code = -32601, message = 'method not found' } }
  end
  return { jsonrpc = '2.0', id = msg.id, result = res }
end

return M
