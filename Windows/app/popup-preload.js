const { contextBridge, ipcRenderer, webUtils } = require('electron')
contextBridge.exposeInMainWorld('panelAPI', {
  onPreferences: (fn) => ipcRenderer.on('preferences', (_, s) => fn(s)),
  command: (name, value) => ipcRenderer.invoke('popup', name, value),
  drop: (files) =>
    ipcRenderer.invoke(
      'popup',
      'drop',
      files.map((f) => webUtils.getPathForFile(f))
    ),
})
