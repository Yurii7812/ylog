'use strict';
const { app, BrowserWindow, ipcMain, dialog, Menu, shell, clipboard } = require('electron');
const fs = require('fs');
const path = require('path');
const os = require('os');
const { createStore } = require('./src/store');

// Wayland で日本語入力（fcitx5 など）を使うため
if (process.platform === 'linux' && !process.env.YLOG_X11) {
  app.commandLine.appendSwitch('enable-wayland-ime');
  app.commandLine.appendSwitch('wayland-text-input-version', '3');
}

const settingsFile = () => path.join(app.getPath('userData'), 'settings.json');
function loadSettings() { try { return JSON.parse(fs.readFileSync(settingsFile(), 'utf8')); } catch { return {}; } }
function saveSettings(s) {
  fs.mkdirSync(path.dirname(settingsFile()), { recursive: true });
  const tmp = settingsFile() + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(s, null, 2));
  fs.renameSync(tmp, settingsFile());
}

// 言葉: 設定（lang）か、パソコンの言語（日本語なら ja、ほかは en）
function lang() {
  if (settings.lang === 'ja' || settings.lang === 'en') return settings.lang;
  return /^ja/i.test(app.getLocale() || '') ? 'ja' : 'en';
}

let win = null;
let store = null;
let settings = {};
let watcher = null;
let migrated = null;
let practice = null; // 練習中なら、練習用の一時フォルダ

// 日記のフォルダを開く（store・見張り・移行）。save=true なら設定に残し、最近の一覧に入れる
function openVault(dir, { save = true } = {}) {
  fs.mkdirSync(dir, { recursive: true });
  store = createStore(dir);
  migrated = null;
  try { const r = store.migrateGroups(); if (r.groups) migrated = r; } catch (e) { console.error('移行できなかった:', e); }
  watch(dir);
  if (save) {
    settings.dir = dir;
    settings.recentDirs = [dir, ...(settings.recentDirs || []).filter((d) => d !== dir)].slice(0, 8);
    saveSettings(settings);
  }
}
function reloadWin() { if (win && !win.isDestroyed()) win.webContents.reload(); }

const PRACTICE_PREFIX = 'ylog-practice-';
function endPractice() {
  if (!practice) return;
  try { fs.rmSync(practice, { recursive: true, force: true }); } catch {}
  practice = null;
}
// 前に閉じ忘れた練習用フォルダを消す
function cleanOldPractice() {
  try {
    for (const n of fs.readdirSync(os.tmpdir())) {
      if (n.startsWith(PRACTICE_PREFIX)) fs.rmSync(path.join(os.tmpdir(), n), { recursive: true, force: true });
    }
  } catch {}
}

async function chooseDir() {
  if (process.env.YLOG_DIR) return path.resolve(process.env.YLOG_DIR);
  if (settings.dir && fs.existsSync(settings.dir)) return settings.dir;
  const r = await dialog.showOpenDialog({ title: lang() === 'ja' ? '日記を置くフォルダを選ぶ' : 'Choose a folder for your journal', properties: ['openDirectory', 'createDirectory'] });
  if (r.canceled || !r.filePaths[0]) return null;
  settings.dir = r.filePaths[0];
  saveSettings(settings);
  return settings.dir;
}

function watch(dir) {
  if (watcher) watcher.close();
  let timer = null;
  const changed = new Set();
  watcher = fs.watch(dir, (ev, name) => {
    if (!name || name.startsWith('.') || !store.isOwnFile(name)) return;
    changed.add(name);
    clearTimeout(timer);
    timer = setTimeout(() => {
      const list = [...changed]; changed.clear();
      if (win && !win.isDestroyed()) win.webContents.send('changed', list);
    }, 150);
  });
}

function api(name, fn) {
  ipcMain.handle(name, async (_e, ...args) => {
    try { return { ok: true, value: await fn(...args) }; } catch (e) { return { ok: false, error: e.message }; }
  });
}

function setupIpc() {
  const s = () => store;
  for (const k of ['listPages', 'latestPage', 'pageView', 'appendBubble', 'addSeparator', 'editBubble', 'deleteBubble',
    'deleteBlockAt', 'getBubble', 'idLabel', 'resolveId', 'linkFor', 'indexView', 'addItem', 'addRefs', 'editItem',
    'deleteItems', 'setTopic', 'topics', 'renameTopic', 'deleteTopic', 'topicExists', 'setLater', 'clearLater', 'marks',
    'laterView', 'refsView', 'threadView', 'search', 'linkInfo', 'today']) {
    api(k, (...a) => s()[k](...a));
  }
  api('saveAttachment', (o) => store.saveAttachment(o));
  api('pickAttachments', async () => {
    const r = await dialog.showOpenDialog(win, { properties: ['openFile', 'multiSelections'] });
    if (r.canceled) return [];
    return r.filePaths.map((f) => store.saveAttachment({ srcPath: f }));
  });
  api('openFile', (f) => shell.openPath(path.join(store.dir, path.basename(f))));
  api('fileUrl', (f) => 'file://' + path.join(store.dir, path.basename(f)).split('/').map(encodeURIComponent).join('/'));
  api('dir', () => store.dir);
  // 設定の画面
  api('vaultInfo', () => ({
    dir: practice ? settings.dir : store.dir,
    recent: (settings.recentDirs || []).filter((d) => d !== store.dir && fs.existsSync(d)),
    fixed: !!process.env.YLOG_DIR, practice: !!practice,
  }));
  api('pickVault', async () => {
    const r = await dialog.showOpenDialog(win, { title: lang() === 'ja' ? '日記を置くフォルダを選ぶ' : 'Choose a folder for your journal', properties: ['openDirectory', 'createDirectory'] });
    if (r.canceled || !r.filePaths[0]) return false;
    endPractice();
    openVault(r.filePaths[0]);
    reloadWin();
    return true;
  });
  api('openVault', (dir) => {
    if (!fs.existsSync(dir)) throw new Error('フォルダがない');
    endPractice();
    openVault(dir);
    reloadWin();
  });
  api('revealVault', () => shell.openPath(practice ? settings.dir : store.dir));
  // 練習: 一時フォルダで触りながら覚える。終わったら消して、元の日記へ戻る
  api('startPractice', () => {
    endPractice();
    practice = fs.mkdtempSync(path.join(os.tmpdir(), PRACTICE_PREFIX));
    openVault(practice, { save: false });
    reloadWin();
  });
  api('endPractice', () => {
    endPractice();
    openVault(process.env.YLOG_DIR ? path.resolve(process.env.YLOG_DIR) : settings.dir, { save: false });
    reloadWin();
  });
  // indexAutoCommit: ← / + を押した時点で新しい項目を確定する（既定）。false で Enter を待つ（画面には出さない設定）
  api('settings', () => ({ indexAutoCommit: settings.indexAutoCommit !== false, panelWidth: settings.panelWidth || null, tutorialSeen: !!settings.tutorialSeen, practice: !!practice, migrated }));
  api('saveUi', (o) => {
    if ('panelWidth' in o) { if (o.panelWidth) settings.panelWidth = o.panelWidth; else delete settings.panelWidth; }
    if ('tutorialSeen' in o) settings.tutorialSeen = !!o.tutorialSeen;
    saveSettings(settings);
  });
  api('setLang', (l) => {
    settings.lang = l === 'en' ? 'en' : 'ja';
    saveSettings(settings);
    if (win) win.webContents.reload();
  });
  ipcMain.on('lang', (e) => { e.returnValue = lang(); });
  api('clipboardHasImage', () => !clipboard.readImage().isEmpty());
  api('pasteImage', () => {
    const img = clipboard.readImage();
    if (img.isEmpty()) return null;
    return store.saveAttachment({ data: img.toPNG(), name: 'paste.png' });
  });
}

// 初めて開いたとき: まず言語を選ぶ（フォルダ選びより前）
async function chooseLang() {
  if (settings.lang === 'ja' || settings.lang === 'en') return;
  const r = await dialog.showMessageBox({
    type: 'question', title: 'ylog', buttons: ['日本語', 'English'], defaultId: /^ja/i.test(app.getLocale() || '') ? 0 : 1,
    cancelId: -1, noLink: true, message: '言語を選んでください\nChoose your language',
  });
  settings.lang = r.response === 0 ? 'ja' : r.response === 1 ? 'en' : (/^ja/i.test(app.getLocale() || '') ? 'ja' : 'en');
  saveSettings(settings);
}

async function createWindow() {
  settings = loadSettings();
  if (!process.env.YLOG_SHOT) await chooseLang();
  const dir = await chooseDir();
  if (!dir) { app.quit(); return; }
  cleanOldPractice();
  // 旧グループがあれば、インデックスへ移す（元のファイルは old-groups/ に残る）
  openVault(dir, { save: !process.env.YLOG_DIR });
  Menu.setApplicationMenu(null);
  win = new BrowserWindow({
    icon: path.join(__dirname, 'build', 'icon.png'),
    width: 1280, height: 820, minWidth: 420, minHeight: 360,
    backgroundColor: '#17191c',
    title: 'ylog',
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false, sandbox: false },
  });
  win.loadFile(path.join(__dirname, 'renderer', 'index.html'));
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:/.test(url)) shell.openExternal(url);
    return { action: 'deny' };
  });
  win.webContents.on('will-navigate', (e, url) => {
    e.preventDefault();
    if (/^https?:/.test(url)) shell.openExternal(url);
  });
  if (process.env.YLOG_SHOT) {
    // 画面の試験用: 窓の写真を撮って終わる
    win.webContents.once('did-finish-load', () => setTimeout(async () => {
      if (process.env.YLOG_SHOT_JS) { try { await win.webContents.executeJavaScript(fs.readFileSync(process.env.YLOG_SHOT_JS, 'utf8')); } catch (e) { console.error(e); } await new Promise((r) => setTimeout(r, 800)); }
      const img = await win.webContents.capturePage();
      fs.writeFileSync(process.env.YLOG_SHOT, img.toPNG());
      app.quit();
    }, 1500));
  }
}

app.whenReady().then(() => { setupIpc(); createWindow(); });
app.on('window-all-closed', () => app.quit());
app.on('will-quit', () => endPractice());
