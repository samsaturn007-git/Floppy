const { contextBridge, ipcRenderer, webUtils } = require('electron')
contextBridge.exposeInMainWorld('floppy', {
  call: (action, args = {}) => ipcRenderer.invoke('call', action, args),
  drop: (files) => files.map((file) => webUtils.getPathForFile(file)).filter(Boolean),
  on: (fn) => ipcRenderer.on('update', (_, message) => fn(message)),
})
