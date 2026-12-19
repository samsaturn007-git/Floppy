const {
  app,
  BrowserWindow,
  Menu,
  Tray,
  ipcMain,
  dialog,
  shell,
  nativeTheme,
  clipboard,
  safeStorage,
} = require('electron')
const { Worker } = require('worker_threads'),
  fs = require('fs'),
  p = require('path'),
  os = require('os'),
  c = require('crypto')
const { uid, ordinary, check, stamp, reviewedFile, free, safe } = require('./files')
const win = process.platform === 'win32',
  test = !app.isPackaged && process.env.FLOPPY_TEST
const root = test || p.join(win ? process.env.LOCALAPPDATA : app.getPath('userData'), 'Floppy')
if (test) app.setPath('userData', root)
const db = require('./state')(root),
  assets = p.join(__dirname, 'assets'),
  dir = app.isPackaged ? p.dirname(process.execPath) : p.resolve(__dirname, '../build')
let window,
  tray,
  quitting = false,
  seq = 0,
  working = false
const notify = (data = { changed: true }) => window?.webContents.send('update', data)
const drive = require('./cloud').drive({
  root,
  db,
  safeStorage,
  shell,
  bin: p.join(dir, 'floppy-drive.exe'),
  notify,
})
const stop = new Int32Array(new SharedArrayBuffer(4)),
  pending = new Map()
function worker() {
  const w = new Worker(p.join(__dirname, 'engine.js'), { workerData: { root, stop } })
  w.on('message', (m) => {
    if (m.progress) return notify(m)
    const task = pending.get(m.id)
    if (!task) return
    pending.delete(m.id)
    if (m.error) task.reject(Error(m.error))
    else task.resolve(m.result)
  })
  w.on('error', (e) => {
    for (const t of pending.values()) t.reject(e)
    pending.clear()
    notify({ error: e.message })
  })
  return w
}
const engine = worker(),
  meter = worker()
function run(action, args = {}) {
  return new Promise((resolve, reject) => {
    const id = ++seq
    pending.set(id, { resolve, reject })
    ;(action === 'disk' ? meter : engine).postMessage({ id, action, args })
  })
}
function ps(action, args = {}) {
  check(win, 'This action requires Windows.')
  return new Promise((resolve, reject) =>
    require('child_process').execFile(
      p.join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
      [
        '-NoLogo',
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        fs.readFileSync(p.join(__dirname, 'windows.ps1'), 'utf8'),
      ],
      {
        windowsHide: true,
        maxBuffer: 16e6,
        env: { ...process.env, FLOPPY_DATA: JSON.stringify({ action, ...args }) },
      },
      (e, out, err) =>
        e ? reject(Error(err.split('\n')[0] || 'Windows operation failed.')) : resolve(out.trim())
    )
  )
}
const settings = () => db.get('settings', 'user') || {}
async function recycle(path, expected, reviewed, keeper) {
  const j = await run('trashCheck', { path, expected, reviewed })
  if (keeper) {
    check(keeper.path !== path && keeper.identity !== j.identity && keeper.hash === j.hash, 'Keeper changed.')
    await run('trashCheck', { path: keeper.path, expected: j.hash, reviewed: keeper.identity })
  }
  reviewedFile(j.source, j.identity)
  await shell.trashItem(path)
  return db.put('activity', j)
}
async function putBack(id) {
  const j = db.get('activity', id)
  check(j.type === 'Recycle' && !j.undone && !fs.existsSync(j.source), 'Original path is occupied.')
  // Explorer reports the long path even when a TEMP or app path uses 8.3 names.
  const original = p.join(fs.realpathSync.native(ordinary(p.dirname(j.source))), p.basename(j.source))
  await ps('putBack', { path: original, hash: j.hash })
  for (let i = 0; i < 30 && !fs.existsSync(j.source); i++) await new Promise((r) => setTimeout(r, 200))
  await run('trashCheck', { path: j.source, expected: j.hash })
  if (
    j.shortcut &&
    fs.existsSync(j.shortcut) &&
    shell.readShortcutLink(j.shortcut).target === j.cloudTarget
  ) {
    await shell.trashItem(j.shortcut).catch(() => {})
  }
  if (j.offline) {
    const original = db.get('activity', j.offline)
    check(original?.target === j.source)
    fs.chmodSync(j.source, 0o444)
    db.put('activity', { ...original, removed: false })
  }
  db.put('activity', { ...j, undone: true })
}
async function approve({ id, reject, folder }) {
  const r = db.get('requests', id),
    g = db.get('grants', r.grant)
  check(!r.status, 'Already reviewed.')
  if (reject) return db.put('requests', { ...r, status: 'Declined' })
  check(g && g.session === r.session && g.expires > Date.now() && r.expires > Date.now(), 'Access expired.')
  db.put('requests', { ...r, status: 'Reviewed' })
  let j
  if (r.action === 'request_undo') {
    if (db.get('activity', r.prior).type === 'Recycle') await putBack(r.prior)
    else await run('undo', { id: r.prior })
  } else {
    check(stamp(ordinary(r.path)) === r.identity)
    if (r.action === 'propose_organization')
      j = (
        await run('organize', {
          changes: [{ path: r.path, identity: r.identity, name: p.basename(r.path), folder }],
        })
      )[0]
    else if (r.action === 'propose_trash') j = await recycle(r.path, undefined, r.identity)
    else j = (await run('copy', { paths: [r.path], identities: [r.identity], folder: g.folder }))[0]
  }
  db.put('requests', { ...r, status: 'Approved', receipt: j?.id })
}
// Send To supplies an explicit selection. Keep it separate from dropped copy jobs.
const organizeFlag = '--floppy-organize'
const launchIndex = process.argv.indexOf(organizeFlag)
const launchFiles = win && launchIndex >= 0 ? process.argv.slice(launchIndex + 1) : []
let explorerFiles = launchFiles,
  rendererReady = false
function sendTo(enabled) {
  check(win && app.isPackaged, 'Use the Windows package to register with Explorer.')
  const folder = p.join(app.getPath('appData'), 'Microsoft', 'Windows', 'SendTo')
  const link = p.join(folder, 'Organize with Floppy.lnk')
  if (fs.existsSync(link)) {
    const old = shell.readShortcutLink(link)
    check(
      old.args === organizeFlag && old.target.toLowerCase() === process.execPath.toLowerCase(),
      'A different shortcut already uses this name. Check your SendTo folder.'
    )
    if (!enabled) fs.unlinkSync(link)
    return
  }
  if (!enabled) return
  fs.mkdirSync(folder, { recursive: true })
  check(
    shell.writeShortcutLink(link, 'create', { target: process.execPath, args: organizeFlag }),
    'Could not add the Explorer shortcut.'
  )
}
let naming
const actions = {
  explorerSelection() {
    rendererReady = true
    const paths = explorerFiles
    explorerFiles = []
    return paths.length ? run('selection', { paths }) : null
  },
  async suggest({ files }) {
    check(!naming, 'Finish the current suggestions first.')
    const w = new Worker(p.join(__dirname, 'naming.js'), { workerData: files })
    naming = w
    try {
      return await new Promise((resolve, reject) => {
        w.once('message', ({ error, results }) => (error ? reject(Error(error)) : resolve(results)))
        w.once('error', reject)
        w.once('exit', () => reject(Error('Suggestions stopped.')))
      })
    } finally {
      naming = null
      await w.terminate()
    }
  },
  stopSuggestions() {
    return naming?.terminate()
  },
  async pick({ type, multiple, name, start }) {
    const opts = { defaultPath: start || name }
    if (type === 'save') return (await dialog.showSaveDialog(window, opts)).filePath
    const res = await dialog.showOpenDialog(window, {
      ...opts,
      properties: [
        type === 'folder' ? 'openDirectory' : 'openFile',
        ...(multiple ? ['multiSelections'] : []),
      ],
    })
    return multiple ? res.filePaths : res.filePaths[0]
  },
  async system() {
    const volume = test ? p.join(test, 'Disk') : p.parse(os.homedir()).root,
      stat = await fs.promises
        .statfs(volume)
        .catch(async () => JSON.parse(await ps('volume', { path: volume })))
    return {
      volume,
      total: stat.blocks * stat.bsize,
      free: stat.bavail * stat.bsize,
      cpu: os.cpus()[0].model,
      ram: os.totalmem(),
      os: win ? os.version().match(/Windows (?:Server )?\d+/i)?.[0] || 'Windows' : os.type(),
      downloads: test || app.getPath('downloads'),
      home: os.homedir(),
      name: win ? 'Windows (' + volume.slice(0, 2) + ')' : 'Local Disk',
      version: app.getVersion(),
      desktop: app.getPath('desktop'),
      documents: app.getPath('documents'),
    }
  },
  async settings(args) {
    if ('sendTo' in args) sendTo(args.sendTo)
    if ('login' in args && win) app.setLoginItemSettings({ openAtLogin: args.login, path: process.execPath })
    if (args.theme) nativeTheme.themeSource = args.theme
    const value = await run('settings', args)
    desktop()
    return value
  },
  storage: () => shell.openExternal('ms-settings:storagesense'),
  uninstall: () => shell.openExternal('ms-settings:appsfeatures'),
  winfsp: () => shell.openExternal('https://winfsp.dev/rel/'),
  clip({ folder, buffer }) {
    const bytes = Buffer.from(buffer)
    check(
      bytes.length <= 256 * 1024 * 1024 && bytes.subarray(0, 4).toString('hex') === '1a45dfa3',
      'Invalid WebM clip.'
    )
    const { staged, write } = require('./files')
    return staged(
      free(p.join(ordinary(folder), 'Floppy Clip.webm')),
      (fd) => write(fd, bytes),
      c.hash('sha256', bytes)
    )
  },
  reader: () => shell.showItemInFolder(p.join(assets, 'Floppy-Recovery.html')),
  reveal: ({ path }) => shell.showItemInFolder(path),
  async folder({ path }) {
    check(fs.statSync(path).isDirectory())
    const err = await shell.openPath(path)
    check(!err, err)
  },
  clipboard: ({ text }) => clipboard.writeText(text),
  async cloudMove({ id, items }) {
    const account = db.get('accounts', id),
      letter = (settings().letter || 'F') + ':'
    check(
      win && account && !account.direct && !drive.mounted() && !fs.existsSync(letter + '\\'),
      'Eject first and reserve your Floppy drive letter.'
    )
    if (settings().metered) check((await ps('metered')) === 'no', 'Transfer paused on a metered network.')
    for (const { path, identity } of items) {
      reviewedFile(path, identity)
      check(
        !/(?:^|[\\/])(onedrive|dropbox|google drive|icloud drive)|\.floppykit$/i.test(path) &&
          !path.startsWith(root) &&
          !path.startsWith('\\\\'),
        'Choose an ordinary local file outside synced storage.'
      )
      const receipt = await run('trashCheck', { path, reviewed: identity })
      const name = await drive.upload({ id, path })
      const target = p.join(letter + '\\', account.name, name)
      const shortcut = free(path + '.lnk')
      check(stamp(path) === receipt.identity && !fs.existsSync(letter + '\\'))
      check(
        shell.writeShortcutLink(shortcut, 'create', { target }) &&
          shell.readShortcutLink(shortcut).target === target,
        'Shortcut could not be verified. Original kept.'
      )
      const j = await recycle(path, receipt.hash, receipt.identity)
      db.put('activity', { ...j, shortcut, cloudTarget: target })
    }
  },
  async apps() {
    if (!win && test) return []
    return JSON.parse(await ps('apps'))
  },
  async extract({ id, folder }) {
    const j = await run('verify', { id })
    check(j.type === 'Archive')
    const dest = free(p.join(ordinary(folder), safe(p.basename(j.source)) + ' restored'))
    fs.mkdirSync(dest)
    await ps('extract', { path: j.target, dest: fs.realpathSync.native(dest) })
    shell.showItemInFolder(dest)
  },
  async archive({ path, folder }) {
    const output = free(p.join(ordinary(folder), safe(p.basename(ordinary(path))) + '.zip'))
    await ps('archive', {
      path: fs.realpathSync.native(path),
      output: p.join(fs.realpathSync.native(p.dirname(output)), p.basename(output)),
    })
    const receipt = await run('trashCheck', { path: output })
    db.put('activity', { ...receipt, type: 'Archive', source: path, target: output })
    shell.showItemInFolder(output)
  },
  async removeOffline({ id }) {
    const j = await run('checkOfflineRemoval', { id })
    reviewedFile(j.target, j.snapshotIdentity)
    fs.chmodSync(j.target, 0o600)
    try {
      const receipt = await recycle(j.target, j.hash, j.snapshotIdentity)
      db.put('activity', { ...receipt, offline: id })
      db.put('activity', { ...j, removed: true })
    } catch (e) {
      if (fs.existsSync(j.target) && stamp(j.target) === j.snapshotIdentity) fs.chmodSync(j.target, 0o444)
      throw e
    }
  },
  async trash({ items, id, keeper }) {
    if (id) {
      const j = await run('verify', { id, original: true })
      return recycle(j.source, j.hash, j.identity)
    }
    for (const item of items) await recycle(item.path, item.hash, item.identity, keeper)
  },
  putBack: ({ id }) => putBack(id),
  async shortcut({ id, folder }) {
    const j = await run('verify', { id })
    const target = free(p.join(ordinary(folder), safe(p.basename(j.source)) + '.lnk'))
    check(
      win &&
        shell.writeShortcutLink(target, 'create', { target: j.target }) &&
        stamp(shell.readShortcutLink(target).target) === stamp(j.target),
      'Could not create shortcut.'
    )
    shell.showItemInFolder(target)
  },
  async plugin({ path, names, folder, output, portable }) {
    ordinary(path)
    if (folder) ordinary(folder)
    const existing = db.get('grants', 'desktop')
    check(!existing || existing.path === path, 'Revoke the desktop plugin before switching folders.')
    const result = await require('./plugin')(output, dir, portable, ps)
    db.put('grants', { id: 'desktop', path, folder, names, session: uid(), expires: Number.MAX_SAFE_INTEGER })
    shell.showItemInFolder(result)
    return result
  },
  grant({ path, names, folder }) {
    ordinary(path)
    if (folder) ordinary(folder)
    const token = c.randomBytes(32).toString('base64url'),
      id = c.hash('sha256', token)
    db.put('grants', { id, path, folder, names, expires: Date.now() + 900000 })
    return JSON.stringify(
      { mcpServers: { floppy: { command: p.join(dir, 'floppy-agent.exe'), env: { FLOPPY_GRANT: token } } } },
      null,
      2
    )
  },
  revoke: ({ id }) => db.drop('grants', id),
  approve,
  async cloud({ method, ...args }) {
    check(
      [
        'add',
        'remove',
        'connect',
        'eject',
        'refresh',
        'list',
        'status',
        'upload',
        'download',
        'resume',
        'forget',
      ].includes(method)
    )
    if (settings().metered && ['upload', 'download', 'resume', 'connect'].includes(method))
      check((await ps('metered')) === 'no', 'Transfer paused on a metered network.')
    return drive[method](args)
  },
  cancel() {
    Atomics.store(stop, 0, 1)
    drive.cancel()
  },
  quit() {
    app.quit()
  },
}
ipcMain.handle('call', async (event, action, args) => {
  check(event.sender === window.webContents && event.senderFrame === window.webContents.mainFrame)
  if (action === 'cancel') return actions.cancel()
  if (!pending.size) Atomics.store(stop, 0, 0)
  if (Object.hasOwn(actions, action)) return actions[action](args)
  check(!['record', 'trashCheck', 'checkOfflineRemoval'].includes(action))
  return run(action, args)
})
function show(page) {
  window.show()
  window.focus()
  if (page) notify({ page })
}
function desktop() {
  require('./tray')(settings().edge, (paths) => {
    show()
    notify({ paths })
  })
  if (settings().tray === false) {
    tray?.destroy()
    tray = null
    return
  }
  if (tray) return
  tray = new Tray(p.join(assets, 'icon.png'))
  tray.setToolTip('Floppy')
  tray.on('click', () => show())
  tray.setContextMenu(
    Menu.buildFromTemplate(
      ['Overview', 'Cloud Drive', 'Organize', 'Activity', 'Agents', 'Settings']
        .map((label) => ({ label, click: () => show(label) }))
        .concat([{ type: 'separator' }, { label: 'Quit Floppy', click: () => app.quit() }])
    )
  )
}
if (!app.requestSingleInstanceLock({ files: launchFiles })) app.exit()
else {
  app.on('second-instance', (_event, _argv, _cwd, data) => {
    if (window) show()
    if (Array.isArray(data?.files) && data.files.length) {
      explorerFiles = data.files
      if (rendererReady) notify({ explorer: true })
    }
  })
  app.whenReady().then(() => {
    app.setAppUserModelId('Floppy.Desktop')
    Menu.setApplicationMenu(null)
    nativeTheme.themeSource = settings().theme || 'system'
    window = new BrowserWindow({
      title: 'Floppy',
      width: 1120,
      height: 810,
      minWidth: 795,
      minHeight: 590,
      backgroundColor: nativeTheme.shouldUseDarkColors ? '#000000' : '#f7f9f8',
      icon: p.join(assets, 'icon.png'),
      webPreferences: {
        preload: p.join(__dirname, 'preload.js'),
        sandbox: true,
        contextIsolation: true,
        nodeIntegration: false,
      },
    })
    window.webContents.on('will-navigate', (e) => e.preventDefault())
    window.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
    window.webContents.session.setPermissionRequestHandler((_wc, _p, cb) => cb(false))
    window.on('close', (e) => {
      if (!quitting) {
        e.preventDefault()
        if (tray) window.hide()
        else app.quit()
      }
    })
    window.loadFile(p.join(__dirname, 'index.html'))
    desktop()
    if (win && settings().mount)
      actions
        .cloud({ method: 'connect' })
        .then(() => notify())
        .catch((e) => notify({ error: e.message }))
    setInterval(async () => {
      if (working || pending.size || (!db.list('jobs').length && !db.list('layouts').length)) return
      working = true
      try {
        Atomics.store(stop, 0, 0)
        await run('tick')
        notify()
      } catch (e) {
        notify({ error: e.message })
      } finally {
        working = false
      }
    }, 60000)
  })
  app.on('before-quit', async (e) => {
    if (quitting) return
    e.preventDefault()
    if (drive.active()) {
      show('Cloud Drive')
      notify({ error: 'Finish or stop the active cloud operation before quitting.' })
      return
    }
    try {
      if (
        pending.size &&
        dialog.showMessageBoxSync(window, {
          message: 'Work is in progress. Quit and interrupt it?',
          buttons: ['Keep running', 'Quit'],
          cancelId: 0,
        }) !== 1
      )
        return
      if (drive.mounted()) await drive.eject()
      quitting = true
      app.quit()
    } catch (err) {
      show('Cloud Drive')
      notify({ error: err.message })
    }
  })
}
