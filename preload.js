'use strict';
const { contextBridge, ipcRenderer, webUtils } = require('electron');

// 画面に渡すのは、この関数だけ
const call = async (name, ...args) => {
  const r = await ipcRenderer.invoke(name, ...args);
  if (!r.ok) throw new Error(r.error);
  return r.value;
};

contextBridge.exposeInMainWorld('ylog', {
  call,
  lang: ipcRenderer.sendSync('lang'),
  pathForFile: (file) => webUtils.getPathForFile(file),
  onChanged: (fn) => ipcRenderer.on('changed', (_e, list) => fn(list)),
});
