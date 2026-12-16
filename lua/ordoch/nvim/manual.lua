-- 設定マニュアル（gh → 設定マニュアル）。2026-12-15。
--   ・同期・MCP の設定の手順を、順番に読めるようにする（yurii-log の中だけで分かる）
--   ・手順の下に、必要なサイトを開く項目・コマンドをコピーする項目を置く（サイトは既定のブラウザで開く）
local i18n = require('ordoch.nvim.i18n')

local M = {}
local function L(ja, e) return i18n.lang() == 'en' and e or ja end

-- 章。steps = 手順（ja, en）、links = { 名前ja, 名前en, url }、copy = { 名前ja, 名前en, 文字 }
local chapters = {
  { key = 'sync',
    title = { '共有クラウドで同期する', 'Sync through a shared cloud folder' },
    short = { 'Google Drive・Dropbox・Syncthing などで、ほかの端末と同じノートに', 'Same notes on every device (Google Drive, Dropbox, Syncthing, ...)' },
    ja = '1. クラウドのアプリ（Google Drive パソコン版・Dropbox・OneDrive など）をパソコンに入れて、ログインします。Syncthing なら端末どうしを直接つなげます。\n2. yurii-log で gh → 同期 →「共有フォルダ」を選び、クラウドの中のフォルダ（例: ~/Dropbox/ordoch）を選びます。ノートの置き場そのものは共有しません。yurii-log がその中に ordoch-sync を作って受け渡しします。\n3. ほかの端末（パソコン・スマホ）でも、同じ共有フォルダを選びます。\n4. 数秒〜数十秒で変更が届きます。ネットが切れていても書けます。\n\nクラウドのアプリを入れたくないときは「クラウドに直接（rclone）」を選ぶと、ブラウザでログインするだけで使えます。',
    en = '1. Install the cloud app (Google Drive for desktop, Dropbox, OneDrive, ...) and sign in. With Syncthing, devices connect directly.\n2. In yurii-log: gh → Sync → "Shared folder", then choose a folder inside the cloud folder (e.g. ~/Dropbox/ordoch). Do not share the notes folder itself; yurii-log creates ordoch-sync inside it.\n3. On the other devices, choose the same shared folder.\n4. Changes arrive in seconds to tens of seconds. You can write offline.\n\nIf you do not want a cloud app, choose "Cloud directly (rclone)" and just sign in in the browser.',
    links = {
      { 'Google Drive パソコン版', 'Google Drive for desktop', 'https://www.google.com/drive/download/' },
      { 'Dropbox', 'Dropbox', 'https://www.dropbox.com/install' },
      { 'Syncthing（クラウドなしで直接）', 'Syncthing (direct, no cloud)', 'https://syncthing.net/downloads/' },
      { 'rclone（クラウドに直接）', 'rclone (cloud directly)', 'https://rclone.org/downloads/' },
    } },
  { key = 'mcp-local',
    title = { 'このパソコンの AI アプリとつなぐ（MCP）', 'Connect AI apps on this computer (MCP)' },
    short = { 'Claude Desktop・Claude Code から。ネットには何も開きません', 'From Claude Desktop / Claude Code. Nothing opens to the internet' },
    ja = '1. gh → MCP →「このパソコンの AI アプリ」を選びます。\n2. Claude Desktop なら「設定をコピー」を選び、Claude Desktop の 設定 → 開発者 → 設定を編集 で開く claude_desktop_config.json に貼って、Claude Desktop を開き直します。\n3. Claude Code なら「Claude Code 用のコマンドをコピー」を選び、端末に貼って実行します。\n4. 「接続を確かめる」で、つながるかを確かめられます。AI には「yurii-log の read_manual を読んで」と頼むと、使い方を教えてくれます。\n\nAI にできること（読むだけ・日記に書き足す・タグを付ける）は「AI に許すこと」で決めます。はじめは読むだけです。',
    en = '1. gh → MCP → choose "AI apps on this computer".\n2. For Claude Desktop, choose "Copy config" and paste it into claude_desktop_config.json (Settings → Developer → Edit config), then restart the app.\n3. For Claude Code, choose "Copy command for Claude Code" and run it in a terminal.\n4. "Test the connection" checks it works. Ask the AI to "read yurii-log\'s read_manual" and it will explain itself.\n\nWhat the AI may do (read only / append to the journal / add tags) is set under "What the AI may do". The default is read only.',
    links = {
      { 'Claude Desktop をダウンロード', 'Download Claude Desktop', 'https://claude.ai/download' },
      { 'Claude Code の MCP の説明', 'Claude Code MCP docs', 'https://docs.claude.com/en/docs/claude-code/mcp' },
    } },
  { key = 'mcp-web',
    title = { 'claude.ai（Web の AI）からつなぐ（Tailscale Funnel）', 'Connect from claude.ai (Tailscale Funnel)' },
    short = { 'yurii-log が起動している間だけ、鍵つきの入口を外に開く', 'Opens a keyed entry to the internet only while yurii-log runs' },
    ja = '1. Tailscale をこのパソコンに入れて、ログインします（個人利用は無料）。端末で: sudo tailscale up\n2. Tailscale の管理画面の DNS で「MagicDNS」と「HTTPS 証明書」をオンにします。\n3. 管理画面のアクセス制御（ACL）で Funnel を許可します。初めて yurii-log が Funnel を開く時、足りない設定があれば、その案内の URL が yurii-log の画面に出ます。\n4. gh → MCP →「Web の AI からも」を選びます。入口の種類は「Tailscale Funnel」のままにします。\n5.「Web 用の URL をコピー」を選び、claude.ai の 設定 → コネクタ → カスタムコネクタを追加 に貼ります。\n\nURL には長い鍵が入っています。人に見せないでください。漏れたら「鍵を作り直す」で古い URL を使えなくできます。yurii-log を閉じると入口も閉じます。',
    en = '1. Install Tailscale on this computer and sign in (free for personal use). In a terminal: sudo tailscale up\n2. In the Tailscale admin console, DNS: turn on MagicDNS and HTTPS certificates.\n3. In the access controls (ACL), allow Funnel. If something is missing when yurii-log first opens Funnel, yurii-log shows the URL that explains it.\n4. gh → MCP → "Web AI too". Keep the tunnel type "Tailscale Funnel".\n5. Choose "Copy web URL" and paste it in claude.ai under Settings → Connectors → Add custom connector.\n\nThe URL contains a long key. Keep it private. If it leaks, use "Renew key". Closing yurii-log closes the entry.',
    links = {
      { 'Tailscale をダウンロード', 'Download Tailscale', 'https://tailscale.com/download' },
      { 'Tailscale 管理画面: DNS', 'Tailscale admin: DNS', 'https://login.tailscale.com/admin/dns' },
      { 'Tailscale 管理画面: アクセス制御（ACL）', 'Tailscale admin: access controls', 'https://login.tailscale.com/admin/acls/file' },
      { 'Funnel の説明（Tailscale）', 'About Funnel (Tailscale)', 'https://tailscale.com/kb/1223/funnel' },
      { 'claude.ai のコネクタ設定', 'claude.ai connector settings', 'https://claude.ai/settings/connectors' },
    },
    copy = { { 'コマンド: sudo tailscale up をコピー', 'Copy: sudo tailscale up', 'sudo tailscale up' } } },
  { key = 'mcp-always',
    title = { 'パソコンを起動していなくても AI に読ませる', 'Let an AI read your notes while the computer is off' },
    short = { '共有クラウド経由・つけっぱなしの機械。どちらも yurii-log の外の準備です', 'Via a shared cloud, or an always-on machine' },
    ja = 'yurii-log の入口は、yurii-log が動いている間だけ開きます。パソコンを消していても読ませたいときは、次のどちらかです。\n\n【A. 共有クラウドを Claude に直接読ませる（いちばん簡単）】\n1. 同期の先を Google Drive にします（「共有フォルダ」で Google Drive の中のフォルダを選ぶ）。\n2. claude.ai の コネクタで Google Drive をつなぎます。\n3. Claude に「Drive の yurii-log フォルダのノートを探して」と頼みます。\n弱点: ファイルとして読むだけです。リプライの連なり・バックリンクをたどる道具や、日記への書き足しは使えません。\n\n【B. つけっぱなしの小さな機械に yurii-log を置く】\nRaspberry Pi や小さなサーバーに yurii-log を入れ、同じ共有クラウド（rclone や Syncthing）で同期します。そこで yurii-log の MCP を開けば、yurii-log の道具がそのまま使えます。入口は Tailscale Funnel で開きます。\n弱点: 機械を自分で用意して管理します。',
    en = 'The entry is only open while yurii-log runs. To let an AI read your notes while your computer is off, pick one:\n\n[A. Let Claude read the shared cloud directly (easiest)]\n1. Sync to a folder inside Google Drive ("Shared folder").\n2. In claude.ai connectors, connect Google Drive.\n3. Ask Claude to "find notes in the yurii-log folder on Drive".\nLimit: files are only read. The reply-chain/backlink tools and writing to the journal are not available.\n\n[B. Run yurii-log on a small always-on machine]\nInstall yurii-log on a Raspberry Pi or small server and sync it through the same shared cloud (rclone or Syncthing). Open yurii-log\'s MCP there and all yurii-log tools work. Use Tailscale Funnel for the entry.\nLimit: you provide and look after the machine.',
    links = {
      { 'claude.ai のコネクタ設定（Google Drive をつなぐ）', 'claude.ai connectors (connect Google Drive)', 'https://claude.ai/settings/connectors' },
      { 'Funnel の説明（Tailscale）', 'About Funnel (Tailscale)', 'https://tailscale.com/kb/1223/funnel' },
    } },
}
M.chapters = chapters

local function tl(t) return L(t[1], t[2]) end

local function open_url(url)
  local ok, err = pcall(vim.ui.open, url)
  if not ok then vim.notify(L('サイトを開けませんでした: ', 'Could not open the site: ') .. url, vim.log.levels.WARN) end
  return err
end

--- 章の画面: 手順を読み、サイトを開く・コピーする
function M.chapter(ch, select)
  local start = require('ordoch.nvim.start')
  local width = math.max(vim.o.columns - 6, 20)
  local header = { tl(ch.title), '' }
  for _, l in ipairs(start.wrap_text(L(ch.ja, ch.en), width)) do header[#header + 1] = l end
  header[#header + 1] = ''
  local items = {}
  for _, l in ipairs(ch.links or {}) do
    items[#items + 1] = { text = L('サイトを開く: ', 'Open site: ') .. tl(l and { l[1], l[2] }), right = l[3],
      action = function() open_url(l[3]) end }
  end
  for _, c in ipairs(ch.copy or {}) do
    items[#items + 1] = { text = tl({ c[1], c[2] }),
      action = function() vim.fn.setreg('+', c[3]); vim.fn.setreg('"', c[3]); vim.notify(L('コピーしました', 'Copied')) end }
  end
  items[#items + 1] = { text = L('マニュアルの一覧へ', 'Back to the manual'), action = function() M.screen() end }
  start.menu('manual/' .. ch.key, header, items, {
    select = select,
    help = { 'j/k 選ぶ', 'Enter 開く', 'BS 一覧へ', 'q 閉じる' },
    keys = { q = start.close_settings, ['<Esc>'] = start.close_settings, gh = start.close_settings, ['<BS>'] = function() M.screen() end },
  })
end

--- 設定マニュアルの一覧
function M.screen(select)
  local start = require('ordoch.nvim.start')
  local items = {}
  for _, ch in ipairs(chapters) do
    items[#items + 1] = { text = tl(ch.title), short = tl(ch.short), desc = tl(ch.short),
      action = function() M.chapter(ch) end }
  end
  start.sub('manual', { L('設定マニュアル', 'Setup manual'), L('手順を読んで、サイトへも飛べます', 'Read the steps, and jump to the sites') }, items, select)
end

--- 同期・MCP の画面に置く項目（その章へ）
function M.item(key)
  for _, ch in ipairs(chapters) do
    if ch.key == key then
      return { text = L('設定マニュアル（手順とサイト）', 'Setup manual (steps and sites)'), desc = tl(ch.short),
        action = function() M.chapter(ch) end }
    end
  end
end

return M
