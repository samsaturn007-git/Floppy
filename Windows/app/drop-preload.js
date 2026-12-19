const { contextBridge, ipcRenderer, webUtils } = require('electron')
contextBridge.exposeInMainWorld('dropFiles', (files) =>
  ipcRenderer.send('drop-files', files.map((x) => webUtils.getPathForFile(x)).filter(Boolean))
)
