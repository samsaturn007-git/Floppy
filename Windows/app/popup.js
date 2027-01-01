// A short-lived, sandboxed surface. Never grant it the main renderer's IPC
// bridge or send it account configuration, clipboard contents or file paths.
const { BrowserWindow, screen, ipcMain, powerMonitor } = require('electron')
const path = require('node:path')
const os = require('node:os')
const allowed = new Set([
  'Quick Actions',
  'Find files',
  'File Shelf',
  'Free Up Space',
  'Cloud Drive',
  'Restore files',
  'Files',
  'Explore Floppy',
  'Desktop',
  'Clipboard',
  'Capture',
  'Integrations',
  'Live status',
  'Space Map',
  'Applications',
  'System Tools',
  'Desktop Utilities',
  'Scan Folder',
  'All Activity',
  'Free space history',
  'Tray settings',
  'Overview',
  'Agents',
])
module.exports = function popup({ settings, show, notify, summary, health }) {
  let view, kind
  const locked = () => process.platform === 'win32' && powerMonitor.getSystemIdleState(1) === 'locked'
  function dismiss() {
    const old = view
    view = null
    old?.destroy()
  }
  function update() {
    if (!view) return
    const s = settings()
    const preferences = Object.fromEntries(
      Object.entries(s).filter(([k]) =>
        /^(theme|lightTheme|darkTheme|depth|reduceMotion|trayTab|trayRate|gauge(CPU|GPU|RAM)|trayLink[0-5])$/.test(
          k
        )
      )
    )
    view.webContents.send('preferences', { kind, preferences })
  }
  async function toggle(next) {
    if (view && kind === next) return dismiss()
    dismiss()
    if (locked()) return
    kind = next
    const ring = kind === 'ring',
      cursor = screen.getCursorScreenPoint()
    const area = screen.getDisplayNearestPoint(cursor).workArea
    const width = Math.min(area.width, ring ? 530 : 398),
      height = Math.min(area.height, ring ? 530 : 610)
    const x = Math.round(Math.max(area.x, Math.min(cursor.x - width / 2, area.x + area.width - width)))
    const y = Math.round(
      Math.max(area.y, Math.min(cursor.y - (ring ? height / 2 : height), area.y + area.height - height))
    )
    const current = new BrowserWindow({
      width,
      height,
      x,
      y,
      frame: false,
      transparent: ring,
      show: false,
      alwaysOnTop: true,
      skipTaskbar: true,
      resizable: false,
      maximizable: false,
      fullscreenable: false,
      webPreferences: {
        preload: path.join(__dirname, 'popup-preload.js'),
        sandbox: true,
        contextIsolation: true,
        nodeIntegration: false,
      },
    })
    view = current
    current.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
    current.webContents.on('will-navigate', (e) => e.preventDefault())
    current.on('blur', () => {
      if (view === current) dismiss()
    })
    current.on('closed', () => {
      if (view === current) view = null
    })
    try {
      await current.loadFile(path.join(__dirname, 'popup.html'))
      if (view !== current) return
      update()
      current.show()
      current.focus()
    } catch (err) {
      if (view === current) {
        dismiss()
        throw err
      }
    }
  }
  ipcMain.handle('popup', async (event, command, value) => {
    if (
      !view ||
      event.sender !== view.webContents ||
      event.senderFrame !== view.webContents.mainFrame ||
      locked()
    )
      return
    if (command === 'close') return dismiss()
    if (command === 'summary' && kind === 'tray') return summary()
    if (command === 'health' && kind === 'tray') {
      const { cpu, gpu, gpuLoad, total, available, battery, power, cycles, batteryHealth, disk, network } =
        await health()
      return {
        cpu,
        gpu,
        gpuLoad,
        total,
        available,
        battery,
        power,
        cycles,
        batteryHealth,
        disk,
        network,
        processor: os.cpus()[0]?.model,
      }
    }
    if (command === 'launch' && allowed.has(value)) {
      dismiss()
      show()
      notify({ shortcut: value })
    }
    if (
      command === 'drop' &&
      kind === 'ring' &&
      Array.isArray(value) &&
      value.length &&
      value.length <= 20 &&
      value.every((x) => typeof x === 'string' && path.isAbsolute(x))
    ) {
      dismiss()
      show()
      notify({ paths: value })
    }
  })
  return { dismiss, toggle, update }
}
