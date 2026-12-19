const { BrowserWindow, screen, ipcMain } = require('electron'),
  p = require('path')
let tray, timer
function enable(on, review) {
  if (!on) {
    clearInterval(timer)
    tray?.destroy()
    tray = null
    ipcMain.removeAllListeners('drop-files')
    return
  }
  if (tray) return
  tray = new BrowserWindow({
    width: 290,
    height: 70,
    frame: false,
    transparent: true,
    resizable: false,
    show: false,
    alwaysOnTop: true,
    skipTaskbar: true,
    focusable: false,
    webPreferences: { preload: p.join(__dirname, 'drop-preload.js'), contextIsolation: true, sandbox: true },
  })
  tray.webContents.on('will-navigate', (e) => e.preventDefault())
  tray.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
  tray.loadFile(p.join(__dirname, 'drop.html'))
  ipcMain.on('drop-files', (event, paths) => {
    if (event.sender !== tray.webContents || !paths.length) return
    tray.hide()
    review(paths)
  })
  timer = setInterval(() => {
    const point = screen.getCursorScreenPoint(),
      bounds = screen.getDisplayNearestPoint(point).bounds
    const x = point.x - bounds.x - bounds.width / 2,
      y = point.y - bounds.y
    if (Math.abs(x) < 145 && y <= 3) {
      tray.setPosition(Math.round(bounds.x + bounds.width / 2 - 145), bounds.y)
      tray.showInactive()
    } else if (Math.abs(x) > 148 || y > 76) tray.hide()
  }, 120)
}
module.exports = enable
