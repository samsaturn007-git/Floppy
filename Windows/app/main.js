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
  powerMonitor,
} = require('electron')
const { Worker } = require('worker_threads'),
  fs = require('fs'),
  p = require('path'),
  os = require('os'),
  c = require('crypto')
const { uid, ordinary, check, stamp, reviewedFile, free, safe } = require('./files')
const win = process.platform === 'win32',
  test = !app.isPackaged && process.env.FLOPPY_TEST
// Let Windows provide caption buttons, hit testing and Snap Layouts.
const canUseMica = win && Number(os.release().split('.')[2]) >= 22621
function captionStyle() {
  const dark = nativeTheme.shouldUseDarkColors
  return {
    color: nativeTheme.shouldUseHighContrastColors ? (dark ? '#000000' : '#ffffff') : '#00000000',
    symbolColor: dark ? '#edf6f1' : '#182923',
    height: 36,
  }
}
function applyWindowTheme() {
  if (!window || window.isDestroyed()) return
  const dark = nativeTheme.shouldUseDarkColors
  const mica =
    canUseMica && !nativeTheme.shouldUseHighContrastColors && !nativeTheme.prefersReducedTransparency
  window.setBackgroundColor(mica ? '#00000000' : dark ? '#000000' : '#f7f8f7')
  if (win) window.setTitleBarOverlay(captionStyle())
  if (canUseMica) window.setBackgroundMaterial(mica ? 'mica' : 'none')
}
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
let transferProgress, trayMenu, scanProgress, chartGroups, appAbort, popup
const freeSpace = require('./free-space')
const volume = test ? p.join(test, 'Disk') : p.parse(os.homedir()).root
function sampleSpace() {
  if (settings().recordSpace === false) return
  try {
    const st = fs.statfsSync(volume)
    freeSpace.sample(db, native.volume(volume), st.bavail * st.bsize)
  } catch {}
}
const notify = (data = { changed: true }) => {
  if (data.scanMeter && scanSignals.has(data.scanMeter.request)) scanProgress = data.scanMeter
  if (data.locked) popup?.dismiss()
  if (data.progress?.total && (drive.active() || storage.busy())) {
    const { label, done, total } = data.progress
    transferProgress = { label, done, total, time: Date.now() }
  }
  window?.webContents.send('update', data)
}
const scope = require('./scope'),
  native = require('./native')
const drive = require('./cloud').drive({
  root,
  db,
  safeStorage,
  shell,
  allowed: (j) => {
    if (j.nativeEdit) return require('./native-edits').permitted(db, root, j)
    scope.protect(j.source, db, root)
    if (!j.placement) return true
    const account = db.get('accounts', j.account)
    if (
      account?.detected === 'Work' ||
      account?.owner !== 'Personal' ||
      (account.maxFile && j.size > account.maxFile)
    )
      return false
    scope.placement({ path: j.source, identity: j.identity }, db, root)
    return true
  },
  checkNetwork: async () => {
    if (settings().metered) check((await ps('metered')) === 'no', 'Waiting for unmetered network.')
  },
  bin: p.join(dir, 'floppy-drive.exe'),
  notify,
})
const access = require('./access')({ db, drive, notify })
const stop = new Int32Array(new SharedArrayBuffer(4)),
  pending = new Map()
function worker(stopFlag = stop) {
  const w = new Worker(p.join(__dirname, 'engine.js'), { workerData: { root, stop: stopFlag } })
  w.on('message', (m) => {
    if (m.progress && w === comparator) return notify({ comparison: m.progress })
    if (m.progress || m.scanMeter) return notify(m)
    const task = pending.get(m.id)
    if (!task) return
    pending.delete(m.id)
    if (m.error) task.reject(Error(m.error))
    else task.resolve(m.result)
  })
  w.on('error', (e) => {
    if (scanEngine === w) scanEngine = null
    if (comparator === w) comparator = null
    for (const [id, t] of pending) {
      if (t.worker !== w) continue
      pending.delete(id)
      t.reject(e)
    }
    notify({ error: e.message })
  })
  return w
}
const engine = worker(),
  meter = worker()
// Pausing a scan must never block navigation, copy verification or a disk measurement.
let scanEngine
const scanSignals = new Map(),
  measures = new Map()
let comparator
async function monitored(action, args) {
  const key = action + ':' + (args.request || 0)
  const flag = new Int32Array(new SharedArrayBuffer(4))
  measures.set(key, flag)
  try {
    return await run(action, { ...args, flag })
  } finally {
    if (measures.get(key) === flag) measures.delete(key)
  }
}
function run(action, args = {}) {
  return new Promise((resolve, reject) => {
    const id = ++seq
    const workerForTask =
      action === 'duplicates' && args.flag
        ? (comparator ??= worker(new Int32Array(new SharedArrayBuffer(4))))
        : action === 'disk' || action === 'drill'
          ? meter
          : action === 'scan' && args.signal
            ? (scanEngine ??= worker(new Int32Array(new SharedArrayBuffer(4))))
            : engine
    pending.set(id, { resolve, reject, worker: workerForTask })
    workerForTask.postMessage({ id, action, args })
  })
}
function ps(action, args = {}, signal) {
  check(win, 'This action requires Windows.')
  return new Promise((resolve, reject) =>
    require('child_process').execFile(
      p.join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
      [
        '-NoLogo',
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        action === 'modernExplorer'
          ? fs.readFileSync(p.join(__dirname, 'modern.ps1'), 'utf8')
          : action === 'lockOwners'
            ? fs.readFileSync(p.join(__dirname, 'locks.ps1'), 'utf8')
            : (action === 'explorerCommand'
                ? fs.readFileSync(p.join(__dirname, 'explorer.ps1'), 'utf8') + '\n'
                : '') + fs.readFileSync(p.join(__dirname, 'windows.ps1'), 'utf8'),
      ],
      {
        signal,
        windowsHide: true,
        timeout:
          action === 'repair' || action === 'archive' || action === 'extract' || action === 'zipFiles'
            ? 600000
            : action === 'selectedInExplorer'
              ? 5000
              : 90000,
        maxBuffer: 16e6,
        env: { ...process.env, FLOPPY_DATA: JSON.stringify({ action, ...args }) },
      },
      (e, out, err) =>
        e ? reject(Error(err.split('\n')[0] || 'Windows operation failed.')) : resolve(out.trim())
    )
  )
}
const settings = () => db.get('settings', 'user') || {}
const retirement = require('./retirement')
const storage = require('./storage')({ db, root, drive, ps, run, settings, notify, test, shell, access })
async function recycle(path, expected, reviewed, keeper, extra = {}) {
  check(reviewed, 'Select and review the original again.')
  if (!scope.inside(path, p.join(root, 'Offline'))) scope.protect(path, db, root)
  else
    check(
      db.list('activity').some((j) => j.type === 'Offline' && j.target === path && j.hash === expected),
      'Review this snapshot first.'
    )
  check(
    !db.list('keepers').some((k) => k.identity === reviewed || k.path.toLowerCase() === path.toLowerCase()),
    'This file is a locked keeper.'
  )
  if (win) {
    const v = await localVolume(path)
    check(v?.recycle, 'Use copy only. Recycling is restricted to fixed NTFS disks.')
  }
  const j = await run('trashCheck', { path, expected, reviewed })
  if (keeper) {
    check(
      (
        await run('duplicates', {
          files: [
            { ...j, path, size: j.size },
            { ...keeper, size: j.size },
          ],
        })
      ).length === 1,
      'Keeper is no longer identical.'
    )
    const locked = db.get('keepers', j.hash)
    check(
      !locked ||
        (locked.path === keeper.path &&
          locked.identity === keeper.identity &&
          (!locked.volume || native.volume(keeper.path) === locked.volume)),
      'Return to the locked keeper or reassign it first.'
    )
    check(keeper.path !== path && keeper.identity !== j.identity && keeper.hash === j.hash, 'Keeper changed.')
    await run('trashCheck', { path: keeper.path, expected: j.hash, reviewed: keeper.identity })
  }
  const original = p.join(fs.realpathSync.native(ordinary(p.dirname(path))), p.basename(path))
  Object.assign(j, extra, { schema: 1, recoverable: false, volume: native.volume(path) })
  db.put('intents', j)
  reviewedFile(j.source, j.identity)
  if (keeper) {
    const lock = db.get('keepers', j.hash)
    check(
      !lock ||
        (lock.path === keeper.path &&
          lock.identity === keeper.identity &&
          (!lock.volume || native.volume(keeper.path) === lock.volume)),
      'Keeper changed.'
    )
    reviewedFile(keeper.path, keeper.identity)
  }
  check(!db.list('keepers').some((k) => k.path.toLowerCase() === path.toLowerCase()), 'Keeper changed.')
  check(!Atomics.load(stop, 0), 'Cancelled. Original kept.')
  if (j.shortcut) {
    await ps('safeSource', { path })
    const account = db.get('accounts', j.account)
    check(
      account &&
        !account.recoveryOnly &&
        (account.path || (account.owner === 'Personal' && account.grant === j.grant)),
      'Account changed. Original kept.'
    )
    if (j.nativeFile) await drive.nativeRoot.verifyShortcut(j)
    check(
      !drive.mounted() &&
        !drive.status().pending &&
        (j.nativeFile || !fs.existsSync(p.parse(j.cloudTarget).root)),
      'Drive letter in use. Original kept.'
    )
    check(!Atomics.load(stop, 0), 'Cancelled. Original kept.')
    j.shortcutIdentity = retirement.link(shell, j)
    db.put('intents', j)
    reviewedFile(j.source, j.identity)
  }
  check(
    !db.list('keepers').some((k) => k.identity === j.identity || k.path.toLowerCase() === path.toLowerCase()),
    'Keeper changed.'
  )
  reviewedFile(path, j.identity)
  await shell.trashItem(path)
  return reconcileBin(j, original)
}
async function reconcileBin(j, original) {
  if (win)
    j.recoverable = await ps('binCheck', { path: original, hash: j.hash }).then(
      (x) => x === 'verified',
      () => false
    )
  return retirement.reconcile(db, j, j.recoverable)
}
async function putBack(id) {
  const j = db.get('activity', id)
  check(
    j.type === 'Recycle' && !j.undone && (!j.volume || native.volume(j.source) === j.volume),
    'Reconnect the original disk.'
  )
  // Explorer reports the long path even when a TEMP or app path uses 8.3 names.
  const original = p.join(fs.realpathSync.native(ordinary(p.dirname(j.source))), p.basename(j.source))
  if (fs.existsSync(j.source)) {
    const target = free(j.source)
    await ps('binCopy', { path: original, hash: j.hash, dest: target })
    await run('trashCheck', { path: target, expected: j.hash })
    if (j.offline) {
      const snapshot = db.get('activity', j.offline)
      check(snapshot?.target === j.source && snapshot.removed && snapshot.hash === j.hash)
      fs.chmodSync(target, 0o444)
      db.atomic(() => {
        db.put('activity', { ...snapshot, target, removed: false })
        db.put('activity', { ...j, undone: true, restoredAt: Date.now(), restoredTo: target })
      })
    } else db.put('activity', { ...j, undone: true, restoredAt: Date.now(), restoredTo: target })
    shell.showItemInFolder(target)
    return
  }
  await ps('putBack', { path: original, hash: j.hash })
  for (let i = 0; i < 30 && !fs.existsSync(j.source); i++) await new Promise((r) => setTimeout(r, 200))
  await run('trashCheck', { path: j.source, expected: j.hash })
  for (const link of [j, ...(j.companions || [])])
    if (retirement.ownedLink(shell, link)) {
      await shell.trashItem(link.shortcut).catch(() => {})
    }
  if (j.offline) {
    const original = db.get('activity', j.offline)
    check(original?.target === j.source)
    fs.chmodSync(j.source, 0o444)
    db.put('activity', { ...original, removed: false })
  }
  db.put('activity', { ...j, undone: true, restoredAt: Date.now() })
}
async function approve({ id, reject, folder }) {
  const r = db.get('requests', id),
    g = db.get('grants', r.grant)
  check(!r.status, 'Already reviewed.')
  if (reject) return db.put('requests', { ...r, status: 'Declined' })
  check(g && g.session === r.session && g.expires > Date.now() && r.expires > Date.now(), 'Access expired.')
  check(
    scope.permitted(r.path, db) && scope.inside(r.path, g.path) && g.folder === r.folder,
    'Access changed.'
  )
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
const quickFlag = '--floppy-actions'
const quickLaunch = process.argv.includes(quickFlag)
const launchIndex = process.argv.indexOf(quickLaunch ? quickFlag : organizeFlag)
const launchFiles = win && launchIndex >= 0 ? process.argv.slice(launchIndex + 1) : []
let explorerFiles = launchFiles,
  explorerQuick = quickLaunch,
  rendererReady = false
function sendTo(enabled, quick = false) {
  const flag = quick ? quickFlag : organizeFlag
  check(win && app.isPackaged, 'Use the Windows package to register with Explorer.')
  const folder = p.join(app.getPath('appData'), 'Microsoft', 'Windows', 'SendTo')
  const link = p.join(folder, quick ? 'Floppy Quick Actions.lnk' : 'Organize with Floppy.lnk')
  if (fs.existsSync(link)) {
    const old = shell.readShortcutLink(link)
    check(
      old.args === flag && old.target.toLowerCase() === process.execPath.toLowerCase(),
      'A different shortcut already uses this name. Check your SendTo folder.'
    )
    if (!enabled) fs.unlinkSync(link)
    return
  }
  if (!enabled) return
  fs.mkdirSync(folder, { recursive: true })
  check(
    shell.writeShortcutLink(link, 'create', { target: process.execPath, args: flag }),
    'Could not add the Explorer shortcut.'
  )
}
let naming, studioWorker
function searchKey(create = false) {
  const file = p.join(root, 'search.key')
  if (!create && !fs.existsSync(file)) return
  check(safeStorage.isEncryptionAvailable(), 'Windows credential protection unavailable.')
  if (!fs.existsSync(file)) {
    check(!db.list('ocr').length, 'Search key missing. Clear the saved index first.')
    fs.writeFileSync(file, safeStorage.encryptString(c.randomBytes(32).toString('hex')), {
      flag: 'wx',
      mode: 0o600,
    })
  }
  return Buffer.from(safeStorage.decryptString(fs.readFileSync(file)), 'hex')
}
async function localVolume(path) {
  const root = p.parse(path).root
  if (
    !win ||
    !/^[a-z]:\\$/i.test(root) ||
    drive.mountedLetter()?.toUpperCase() === root.slice(0, 2).toUpperCase()
  )
    return null
  const v = JSON.parse(await ps('volume', { path: root }))
  if (
    !['Fixed', 'Removable'].includes(v.type) ||
    !Number.isSafeInteger(v.bavail) ||
    v.bavail < 0 ||
    !Number.isSafeInteger(v.blocks) ||
    v.bavail > v.blocks
  )
    return null
  return {
    id: native.volume(path),
    name: root.slice(0, 2),
    free: v.bavail,
    total: v.blocks,
    recycle: v.type === 'Fixed' && v.format === 'NTFS',
  }
}
const pc = require('./desktop')({
  electron: require('electron'),
  ps,
  settings,
  run,
  db,
  root,
  assets,
  ring: () => popup.toggle('ring'),
  window: () => window,
  show,
  notify,
  recycle,
})
const licensing = p.join(assets, 'Activation.json')
const activationConfig = win && fs.existsSync(licensing) ? JSON.parse(fs.readFileSync(licensing)) : null
async function moveReviewed({ id, items, checkSpace }) {
  const account = db.get('accounts', id),
    letter = (settings().letter || 'F') + ':'
  check(
    win &&
      account &&
      !account.recoveryOnly &&
      !account.direct &&
      (!account.path || (!drive.mounted() && !fs.existsSync(letter + '\\'))),
    'Reserve your Floppy drive letter and finish saves.'
  )
  if (settings().metered) check((await ps('metered')) === 'no', 'Transfer paused on a metered network.')
  if (!account.path) {
    const review = await storage.reviewPlan({ id, items, volume: native.volume(items[0].path), move: true })
    check(!Number.isInteger(review.locked), 'File in use. Review the move in Free Up Space.')
    return storage.place(review, recycle)
  }
  if (checkSpace) {
    const plan = require('./space-plan')
    check(
      items.length === 1 &&
        plan.local(items[0], db.list('locations'), db.list('accounts')) &&
        (await localVolume(items[0].path)),
      'Choose one local file outside managed folders.'
    )
    const report = await drive.capacity({ id })
    check(
      !report.letter && plan.rank([account], fs.statSync(items[0].path).size, report)[0]?.fits,
      'Available space changed or could not be checked. Review the account again.'
    )
  }
  for (const { path, identity } of items) {
    reviewedFile(path, identity)
    check(
      !/(?:^|[\\/])(onedrive|dropbox|pcloud(?: drive| sync)?|drime(?: drive| sync)?|google drive|icloud drive)|\.floppykit$/i.test(
        path
      ) &&
        !path.startsWith(root) &&
        !path.startsWith('\\\\'),
      'Choose an ordinary local file outside synced storage.'
    )
    await ps('safeSource', { path })
    const receipt = await run('trashCheck', { path, reviewed: identity })
    const name = await drive.upload({ id, path }, receipt.hash)
    const target = p.join(letter + '\\', account.name, name)
    const shortcut = free(path + '.lnk')
    check(stamp(path) === receipt.identity && !fs.existsSync(letter + '\\'))
    await recycle(path, receipt.hash, receipt.identity, null, {
      shortcut,
      cloudTarget: target,
      grant: account.grant,
      account: id,
      remote: name,
    })
  }
}
const updates = require('./updates').controller({
  app,
  dialog,
  Notification: require('electron').Notification,
  db,
  settings,
  notify,
  show,
  window: () => window,
  blocked: () =>
    quitting ||
    access.busy() ||
    drive.active() ||
    storage.busy() ||
    studioWorker ||
    scanSignals.size ||
    measures.size ||
    appAbort ||
    pending.size,
})
const actions = {
  checkUpdates: () => updates.check(true),
  reviewUpdate: () => updates.review(),
  activation: require('./activation')({ db, safeStorage, config: activationConfig }),
  ...pc.actions,
  reopenBrowser: () => drive.reopenBrowser(),
  cancelSignIn: () => drive.cancelSignIn(),
  activityFolder: () => shell.openPath(root),
  privacySettings: () => shell.openExternal('ms-settings:privacy'),
  ring: () => popup.toggle('ring'),
  openTray: () => popup.toggle('tray'),
  hideWindow: () => {
    if (tray) window.hide()
  },
  chartUpdate: ({ groups }) => {
    chartGroups = groups
  },
  freeHistory: ({ period }) => freeSpace.read(db, native.volume(volume) || '', period),
  clearFreeHistory: () => {
    const id = native.volume(volume)
    if (id) db.drop('freeSpace', id)
  },
  leaveScan({ names }) {
    return (
      dialog.showMessageBoxSync(window, {
        type: 'question',
        message: 'Leave while work is in progress?',
        detail: names.join(', ') + '. Aborting discards partial results. Your files will stay in place.',
        buttons: ['Continue in Background', 'Abort and Leave'],
        defaultId: 0,
        cancelId: 0,
      }) === 1
    )
  },
  disk: (args) => monitored('disk', args),
  drill: (args) => monitored('drill', args),
  duplicates: (args) => monitored('duplicates', args),
  abortMeter({ request, drill }) {
    const flag = measures.get((drill ? 'drill' : 'disk') + ':' + request)
    if (flag) Atomics.store(flag, 0, 1)
  },
  abortComparison() {
    const flag = measures.get('duplicates:0')
    if (flag) Atomics.store(flag, 0, 1)
  },
  abortApps() {
    appAbort?.abort()
  },
  pressure({ id, enabled, snooze }) {
    const disk = db.get('volumes', id)
    check(disk)
    db.put('volumes', {
      ...disk,
      alerts: !!enabled,
      quietUntil: snooze ? Date.now() + 86400000 : 0,
      lowSince: null,
    })
  },
  shelfDrag({ id }) {
    const x = db.get('shelf', id)
    check(x && window.isFocused())
    scope.protect(x.path, db, root)
    reviewedFile(x.path, x.identity)
    window.webContents.startDrag({ file: x.path, icon: p.join(assets, 'icon.png') })
  },
  terminal({ path, identity }) {
    check(win && identity, 'Choose a local Windows file.')
    scope.protect(path, db, root)
    reviewedFile(path, identity)
    const child = require('child_process').spawn(
      p.join(process.env.SystemRoot, 'System32', 'cmd.exe'),
      ['/d'],
      { cwd: p.dirname(path), detached: true, stdio: 'ignore', windowsHide: false, shell: false }
    )
    return new Promise((resolve, reject) => {
      child.once('error', reject)
      child.once('spawn', () => {
        child.unref()
        resolve()
      })
    })
  },
  volumes: storage.volumes,
  volumeTarget: storage.target,
  accountPolicy: storage.owner,
  room: storage.room,
  async lockOwners({ path, identity, key }) {
    check(win && identity && (!key || /^\d+-\d+$/.test(key)))
    scope.protect(path, db, root)
    reviewedFile(path, identity)
    const owners = JSON.parse(await ps('lockOwners', { path, key }))
    if (key)
      check(
        owners.some((x) => x.key === key && x.opened),
        'Switch to the application from the taskbar.'
      )
    return owners
  },
  remaining({ id }) {
    check(!storage.busy())
    return require('./batches').remaining(db, id)
  },
  dismissBatch({ id }) {
    check(!storage.busy())
    db.drop('placements', id)
  },
  route: storage.route,
  reviewPlan: storage.reviewPlan,
  place: (args) => storage.place(args, recycle),
  network: ({ online }) => storage.online(!!online),
  onTop: ({ value }) => window.setAlwaysOnTop(!!value),
  async studio({ items, options, folder }) {
    check(!studioWorker, 'Finish the active export.')
    const w = new Worker(p.join(__dirname, 'studio.js'), {
      workerData: { root, items, options, folder, stop },
      resourceLimits: { maxOldGenerationSizeMb: 512 },
    })
    studioWorker = w
    const timer = setTimeout(() => {
      Atomics.store(stop, 0, 1)
    }, 240000)
    try {
      return await new Promise((resolve, reject) => {
        w.once('message', (m) => (m.error ? reject(Error(m.error)) : resolve(m.result)))
        w.once('error', reject)
        w.once('exit', () => reject(Error('Studio stopped.')))
      })
    } finally {
      clearTimeout(timer)
      studioWorker = null
      await w.terminate()
    }
  },
  sample() {
    const folder = fs.mkdtempSync(p.join(app.getPath('temp'), 'Floppy sample '))
    for (const name of ['sample.png', 'video.webm', 'sample.pdf'])
      fs.copyFileSync(p.join(assets, name), p.join(folder, name))
    fs.copyFileSync(p.join(assets, 'sample.pdf'), p.join(folder, 'Invoice.pdf'))
    return folder
  },
  profile() {
    return [
      ...new Set(
        ['desktop', 'documents', 'downloads', 'pictures', 'videos', 'music'].map((k) =>
          test ? p.join(test, 'Disk', k) : app.getPath(k)
        )
      ),
    ].map((path) => ({
      path,
      local:
        native.local(path) &&
        !native.blocked(path) &&
        scope.permitted(path, db) &&
        !/(onedrive|dropbox|pcloud(?: drive| sync)?|drime(?: drive| sync)?|google drive|icloud drive)/i.test(
          path
        ),
    }))
  },
  async copySelection({ files }) {
    check(files.length > 0 && files.length <= 20, 'Choose up to 20 files for the clipboard.')
    const paths = files.map((x) => x.path)
    const current = await run('selection', { paths, quick: true })
    check(
      current.files?.every((x, i) => x.identity === files[i].identity),
      'Selection changed.'
    )
    if (win) await ps('copySelection', { paths })
  },
  async readSelection({ files }) {
    const paths = win ? JSON.parse(await ps('readSelection')) : files.map((x) => x.path)
    const result = await run('selection', { paths, quick: true })
    check(
      result.files && (win || result.files.every((x, i) => x.identity === files[i].identity)),
      'Choose local files to paste.'
    )
    return result.files
  },
  async explorerSelection() {
    rendererReady = true
    const paths = explorerFiles
    explorerFiles = []
    const quick = explorerQuick
    return paths.length ? { ...(await run('selection', { paths, quick })), quick } : null
  },
  scanControl({ request, operation }) {
    const signal = scanSignals.get(request)
    if (scanProgress?.request === request) scanProgress.paused = operation === 'pause'
    if (!signal || Atomics.load(signal, 0) === 2) return
    check(['pause', 'resume', 'cancel'].includes(operation))
    Atomics.store(signal, 0, { pause: 1, resume: 0, cancel: 2 }[operation])
    Atomics.notify(signal, 0)
  },
  async scan({ path, drive, request, personal }) {
    if (!drive) check(!scope.inside(path, root) || !!test, 'Choose a folder outside Floppy data.')
    let key
    if (!drive)
      try {
        key = searchKey()
      } catch {}
    if (request == null) return run('scan', { path, drive, key })
    check(Number.isSafeInteger(request) && request > 0 && !scanSignals.has(request))
    const signal = new Int32Array(new SharedArrayBuffer(4))
    scanSignals.set(request, signal)
    try {
      return await run('scan', { path, drive, key, signal, request, personal })
    } finally {
      scanSignals.delete(request)
      if (scanProgress?.request === request) scanProgress = null
    }
  },
  searchText({ query }) {
    return run('searchText', { query, key: searchKey() })
  },
  async clearText() {
    check(!naming, 'Finish indexing first.')
    await run('clearText')
    fs.rmSync(p.join(root, 'search.key'), { force: true })
  },
  async suggest({ files, index = false, persist = false }) {
    check(!naming, 'Finish the current suggestions first.')
    check(files.length <= 500, 'Select up to 500 files.')
    if (index) for (const x of files) scope.protect(x.path, db, root)
    const w = new Worker(p.join(__dirname, 'naming.js'), { workerData: { files, index } })
    naming = w
    try {
      const texts = await new Promise((resolve, reject) => {
        w.once('message', ({ error, results }) => (error ? reject(Error(error)) : resolve(results)))
        w.once('error', reject)
        w.once('exit', () => reject(Error('Suggestions stopped.')))
      })
      if (index && persist) await run('saveText', { files, texts, key: searchKey(true) })
      return texts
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
  async exportReceipts({ folder }) {
    scope.protect(folder, db, root)
    const path = free(p.join(folder, 'Floppy activity.json'))
    const records = db
      .list('activity')
      .map(({ type, source, target, remote, size, hash, undone, recoverable, pending, time }) => ({
        type,
        source,
        target,
        remote,
        size,
        hash,
        undone,
        recoverable,
        pending,
        time,
      }))
    const data = Buffer.from(JSON.stringify({ schema: 1, records }, null, 2))
    const { staged, write } = require('./files')
    return staged(path, (fd) => write(fd, data), c.hash('sha256', data))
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
      windows: win,
      activation: !!activationConfig,
      modernExplorer:
        win &&
        app.isPackaged &&
        Number(os.release().split('.')[2]) >= 22000 &&
        fs.existsSync(p.join(assets, 'Floppy-Explorer.msix')),
      codecs: require('./media').ready(),
      cpu: os.cpus()[0].model,
      ram: os.totalmem(),
      os: win ? os.version().match(/Windows (?:Server )?\d+/i)?.[0] || 'Windows' : os.type(),
      downloads: test || app.getPath('downloads'),
      home: test ? p.join(test, 'Disk') : os.homedir(),
      name: win ? 'Windows (' + volume.slice(0, 2) + ')' : 'Local Disk',
      version: app.getVersion(),
      desktop: app.getPath('desktop'),
      documents: app.getPath('documents'),
    }
  },
  async settings(args) {
    if ('hotkey' in args) {
      pc.hotkey(args.hotkey)
      if (!settings().hotkey && !settings().shortcutAction && !args.shortcutAction)
        args.shortcutAction = 'Action Ring'
    }
    if ('clips' in args) pc.watch(args.clips)
    if ('mount' in args) db.put('supervisor', { id: 'drive', wanted: !!args.mount })
    check(!('letter' in args), 'Use the drive letter review in Cloud Drive.')
    if ('modernExplorer' in args) {
      check(
        win && app.isPackaged && typeof args.modernExplorer === 'boolean',
        'Use the installed Windows 11 package.'
      )
      await ps('modernExplorer', {
        exe: process.execPath,
        enable: args.modernExplorer,
        version: require('../package.json').windowsVersion,
      })
    }
    if ('explorerCommand' in args) {
      check(win && app.isPackaged, 'Use the Windows package to register with Explorer.')
      await ps('explorerCommand', { exe: process.execPath, enable: !!args.explorerCommand })
    }
    if ('quickSend' in args) sendTo(args.quickSend, true)
    if ('sendTo' in args) sendTo(args.sendTo)
    if ('login' in args && win) app.setLoginItemSettings({ openAtLogin: args.login, path: process.execPath })
    if (args.theme) nativeTheme.themeSource = args.theme
    const value = await run('settings', args)
    if (args.recordSpace === false) actions.clearFreeHistory()
    if (args.recordSpace === true) sampleSpace()
    desktop()
    popup?.update()
    return value
  },
  storage: () => shell.openExternal('ms-settings:storagesense'),
  uninstall: () => shell.openExternal('ms-settings:appsfeatures'),
  winfsp: () => shell.openExternal('https://winfsp.dev/rel/'),
  providerSite: ({ id }) => {
    const provider = db.get('accounts', id)?.provider
    check(['Drime', 'pCloud'].includes(provider))
    return shell.openExternal(provider === 'Drime' ? 'https://app.drime.cloud/' : 'https://my.pcloud.com/')
  },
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
  async cloudMove(args) {
    check(
      !storage.busy() && (!drive.nativeRoot.enabled() || drive.nativeRoot.enabled(args.id)),
      'Connect Cloud Files on this account or choose copy only.'
    )
    const { id } = args
    if (db.get('accounts', id)?.path) return access.withDrive(() => moveReviewed(args), { id })
    return moveReviewed(args)
  },

  async apps() {
    if (!win && test) return []
    const abort = new AbortController()
    appAbort = abort
    try {
      return JSON.parse(await ps('apps', {}, abort.signal))
    } finally {
      if (appAbort === abort) appAbort = null
    }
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
    if (j.pin) {
      check(!storage.busy(), 'Finish the reviewed transfer first.')
      if (settings().metered) check((await ps('metered')) === 'no', 'Waiting for an unmetered network.')
      await access.withDrive(() => drive.verifyPin(j), { id: j.account })
    }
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
    if (!id)
      check(
        items.length &&
          items.every((x) => x.identity) &&
          new Set(items.map((x) => x.identity)).size === items.length,
        'Choose distinct reviewed originals.'
      )
    if (id) {
      const j = await run('verify', { id, original: true })
      return recycle(j.source, j.hash, j.identity)
    }
    // Confirm raw selections in the trusted process, independently of renderer
    // contents. A copy receipt uses the separate verified-restore branch above.
    check(items.length <= 20, 'Review up to 20 originals at a time.')
    for (const item of items) {
      scope.protect(item.path, db, root)
      reviewedFile(item.path, item.identity)
    }
    const { response } = await dialog.showMessageBox(window, {
      type: 'warning',
      message: 'Send the selected originals to the Recycle Bin?',
      detail:
        items.map((x) => x.path).join('\n') + '\n\nThere may be no backup. Retention depends on Windows.',
      buttons: ['Keep files', 'Recycle'],
      cancelId: 0,
      defaultId: 0,
      noLink: true,
    })
    check(response === 1, 'Cancelled. Originals kept.')
    for (const item of items) await recycle(item.path, item.hash, item.identity, keeper)
  },
  async recheckBin({ id }) {
    const item = db.get('activity', id)
    check(
      item?.type === 'Recycle' &&
        !item.undone &&
        (!item.volume || native.volume(item.source) === item.volume),
      'Reconnect the original drive.'
    )
    const original = p.join(fs.realpathSync.native(ordinary(p.dirname(item.source))), p.basename(item.source))
    check(
      (await ps('binCheck', { path: original, hash: item.hash })) === 'verified',
      'Check Recycle Bin manually.'
    )
    return db.put('activity', { ...item, recoverable: true })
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
    scope.protect(path, db, root)
    if (folder) scope.protect(folder, db, root)
    const existing = db.get('grants', 'desktop')
    check(!existing || existing.path === path, 'Revoke the desktop plugin before switching folders.')
    const result = await require('./plugin')(output, dir, portable, ps)
    db.put('grants', { id: 'desktop', path, folder, names, session: uid(), expires: Number.MAX_SAFE_INTEGER })
    shell.showItemInFolder(result)
    return result
  },
  grant({ path, names, folder }) {
    scope.protect(path, db, root)
    if (folder) scope.protect(folder, db, root)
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
        'native',
        'nativePage',
        'nativeRelease',
        'upgradeProvider',
        'recoveryMode',
        'remove',
        'connect',
        'eject',
        'refresh',
        'list',
        'page',
        'indexNames',
        'searchNames',
        'forgetNames',
        'status',
        'capacity',
        'compare',
        'stopCapacity',
        'upload',
        'download',
        'recheck',
        'pin',
        'resume',
        'forget',
        'resumeUpload',
        'forgetUpload',
        'cleanup',
        'retry',
        'release',
      ].includes(method)
    )
    if (!['status', 'stopCapacity'].includes(method))
      check(!storage.busy(), 'Finish the reviewed transfer before changing the drive.')
    if (['connect', 'eject', 'capacity'].includes(method))
      check(!access.busy(), 'Wait for the queued operation.')
    if (method === 'connect') return storage.connect()
    if (method === 'eject') return storage.eject()
    if (method === 'nativeRelease') {
      check(win && drive.nativeRoot.enabled(args.id), 'Connect the reviewed Cloud Files folder.')
      return access.withDrive(() => drive.nativeRoot.release(args), { id: args.id })
    }
    if (method === 'nativePage') return drive.nativeRoot.page(args)
    if (method === 'native') {
      check(win && !drive.nativeRoot.busy(args.id), 'Wait for this account to finish its current operation.')
      if (args.op === 'enable')
        check(!drive.status().pending && !drive.status().unavailable, 'Finish pending saves first.')
      return access.withDrive(
        async (resumeWinFsp) => {
          const value = await drive.nativeRoot.action({ ...args, resumeWinFsp })
          if (args.op === 'rollback' && value.restoreWinFsp)
            try {
              await storage.connect()
            } catch {
              notify({
                error: 'Cloud Files disconnected. Check the WinFsp driver and drive letter before mounting.',
              })
            }
          return value
        },
        { id: args.id, exclusive: ['enable', 'rollback'].includes(args.op) }
      )
    }
    if (['recoveryMode', 'remove'].includes(method))
      check(!drive.nativeRoot.enabled(args.id), 'Switch back from Cloud Files first.')
    if (method === 'recoveryMode')
      return access.withDrive(
        () => {
          drive.recoveryMode(args)
          storage.cancel()
        },
        { id: args.id, exclusive: true }
      )
    if (method === 'upload') {
      args = { id: args.id, path: args.path, dir: args.dir }
    }
    if (method === 'upload') scope.protect(args.path, db, root)
    if (method === 'download') scope.protect(args.folder, db, root)
    if (
      settings().metered &&
      !(method === 'resume' && db.get('transfers', args.id)?.verified) &&
      [
        'upload',
        'download',
        'recheck',
        'pin',
        'resume',
        'resumeUpload',
        'cleanup',
        'connect',
        'capacity',
        'compare',
        'list',
        'page',
        'indexNames',
        'upgradeProvider',
      ].includes(method)
    )
      check((await ps('metered')) === 'no', 'Transfer paused on a metered network.')
    if (
      [
        'status',
        'retry',
        'release',
        'refresh',
        'capacity',
        'stopCapacity',
        'forget',
        'forgetUpload',
        'searchNames',
        'forgetNames',
      ].includes(method)
    )
      return drive[method](args)
    const from = { resume: 'transfers', resumeUpload: 'uploads', recheck: 'activity' }[method]
    const id = from ? db.get(from, args.id)?.account : method === 'add' ? null : args.id
    return access.withDrive(() => drive[method](args), {
      id,
      page: method === 'page' ? { dir: args.dir ?? '', cursor: args.cursor } : undefined,
      exclusive: ['remove', 'add', 'upgradeProvider'].includes(method),
    })
  },
  cancel() {
    Atomics.store(stop, 0, 1)
    storage.cancel()
    access.cancel()
    drive.cancel()
    naming?.terminate()
  },
  quit() {
    app.quit()
  },
}
ipcMain.handle('call', async (event, action, args) => {
  check(event.sender === window.webContents && event.senderFrame === window.webContents.mainFrame)
  if (action === 'cancel') return actions.cancel()
  if (!studioWorker && ![...pending.values()].some((task) => task.worker !== scanEngine))
    Atomics.store(stop, 0, 0)
  if (Object.hasOwn(actions, action)) return actions[action](args)
  check(
    ![
      'saveText',
      'careReview',
      'careFiles',
      'project',
      'record',
      'trashCheck',
      'checkOfflineRemoval',
      'plannedCopy',
      'placementFiles',
    ].includes(action)
  )
  return run(action, args)
})
function show(page) {
  window.show()
  window.focus()
  if (page) notify({ page })
}
async function monitorSpace() {
  if (!win || powerMonitor.getSystemIdleState(1) === 'locked') return
  for (const v of db.list('volumes').filter((v) => v.alerts)) {
    try {
      if (native.volume(v.path) !== v.id) continue
      const stats = await fs.promises.statfs(v.path)
      const disk = db.get('volumes', v.id)
      if (!disk?.alerts || disk.path !== v.path || native.volume(v.path) !== v.id) continue
      const { disk: next, alert } = require('./pressure').sample(disk, stats.bavail * stats.bsize)
      db.put('volumes', next)
      if (alert) {
        const notice = new (require('electron').Notification)({
          title: 'Low space on ' + v.name,
          body: 'Below your target for three minutes. Open Floppy to review or snooze.',
        })
        notice.on('click', () => {
          show()
          notify({ room: v.id })
        })
        notice.show()
      }
    } catch {}
  }
}
let lastCpu
function trayStatus() {
  if (!tray) return
  const v = db.get('volumes', settings().pinnedDisk || '') || db.list('volumes')[0]
  const jobs = db.list('uploads')
  let status = 'Floppy'
  const live = settings().trayValue
  if (live === 'RAM') status += ' · RAM ' + Math.round(100 * (1 - os.freemem() / os.totalmem())) + '%'
  else if (live === 'CPU') {
    const current = os.cpus().reduce(
      (v, cpu) => ({
        idle: v.idle + cpu.times.idle,
        total: v.total + Object.values(cpu.times).reduce((a, b) => a + b, 0),
      }),
      { idle: 0, total: 0 }
    )
    if (lastCpu && current.total > lastCpu.total)
      status +=
        ' · CPU ' +
        Math.round(100 * (1 - (current.idle - lastCpu.idle) / (current.total - lastCpu.total))) +
        '%'
    lastCpu = current
  } else if (v && live !== 'Off')
    try {
      if (native.volume(v.path) === v.id) {
        const st = fs.statfsSync(v.path)
        status += ' · ' + v.name + ' ' + ((st.bavail * st.bsize) / 1e9).toFixed(1) + ' GB free'
      }
    } catch {}
  const moving = drive.downloading() || (jobs.length && drive.active()) || storage.busy()
  const stopItem = trayMenu?.getMenuItemById('stop-transfer')
  if (stopItem) stopItem.enabled = !!moving
  if (moving && transferProgress && Date.now() - transferProgress.time < 15000) {
    const { label, done, total } = transferProgress
    status += ' · ' + label + ' ' + Math.min(100, Math.floor((100 * done) / total)) + '%'
  } else if (!moving) transferProgress = null
  const downloads = db.list('transfers')
  if (downloads.length) status += ' · ' + downloads.length + ' downloads'
  if (jobs.length) status += ' · ' + jobs.length + ' uploads · ' + jobs[0].phase
  if (drive.mounted())
    try {
      const report = require('./cloud').heartbeat(p.join(root, 'Live.json'))
      status += report.unavailable ? ' · Check drive' : ' · ' + report.pending + ' saves'
    } catch {}
  tray.setToolTip(status.slice(0, 120))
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
  tray = new Tray(p.join(assets, 'FloppySmall.png'))
  tray.setToolTip('Floppy')
  trayStatus()
  tray.on('click', () => popup.toggle('tray').catch((e) => notify({ error: e.message })))
  tray.on('double-click', () => {
    popup.dismiss()
    show()
  })
  tray.setContextMenu(
    (trayMenu = Menu.buildFromTemplate(
      ['Overview', 'Files', 'Starter', 'Cloud Drive', 'Organize', 'Activity', 'Agents', 'Settings']
        .map((label) => ({ label, click: () => show(label) }))
        .concat([
          {
            id: 'stop-transfer',
            label: 'Stop transfer',
            enabled: false,
            click: () => {
              if (drive.active() || storage.busy()) {
                actions.cancel()
                show('Activity')
              }
            },
          },
          { type: 'separator' },
          {
            label: 'Check for Updates…',
            click: () => {
              show()
              updates.check(true).catch((e) => notify({ error: e.message }))
            },
          },
          { label: 'Quit Floppy', click: () => app.quit() },
        ])
    ))
  )
}
if (!app.requestSingleInstanceLock({ files: launchFiles, quick: quickLaunch })) app.exit()
else {
  app.on('second-instance', (_event, _argv, _cwd, data) => {
    if (window) show()
    if (Array.isArray(data?.files) && data.files.length) {
      explorerQuick = !!data.quick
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
      minWidth: 480,
      minHeight: 410,
      backgroundColor: nativeTheme.shouldUseDarkColors ? '#000000' : '#f7f8f7',
      ...(win ? { titleBarStyle: 'hidden', titleBarOverlay: captionStyle() } : {}),
      icon: p.join(assets, 'icon.png'),
      webPreferences: {
        preload: p.join(__dirname, 'preload.js'),
        sandbox: true,
        contextIsolation: true,
        nodeIntegration: false,
      },
    })
    applyWindowTheme()
    updates.start()
    window.webContents.on('did-finish-load', () => notify({ release: updates.status() }))
    nativeTheme.on('updated', applyWindowTheme)
    window.once('closed', () => nativeTheme.off('updated', applyWindowTheme))
    window.webContents.on('did-start-loading', () => {
      for (const request of scanSignals.keys()) actions.scanControl({ request, operation: 'cancel' })
    })
    window.webContents.on('will-navigate', (e) => e.preventDefault())
    window.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
    window.webContents.session.setPermissionRequestHandler((_wc, _p, cb) => cb(false))
    window.on('close', (e) => {
      if (!quitting) {
        e.preventDefault()
        if (tray && (scanSignals.size || measures.size || appAbort)) notify({ closeRequested: true })
        else if (tray) window.hide()
        else app.quit()
      }
    })

    popup = require('./popup')({
      settings,
      show,
      notify,
      health: () => pc.actions.health({ compact: true }),
      summary: () => {
        const stat = fs.statfsSync(volume)
        const activity = db.list('activity')
        const pending =
          activity.filter((x) => x.pending).length + db.ids('uploads').length + db.ids('transfers').length
        return {
          disk: { total: stat.blocks * stat.bsize, free: stat.bavail * stat.bsize },
          groups: chartGroups,
          scan: scanProgress,
          pending,
          progress: transferProgress,
          requests: db.list('requests').filter((x) => !x.status).length,
          recent: activity
            .filter((x) => !x.pending)
            .sort((a, b) => b.time - a.time)
            .slice(0, 6)
            .map(({ type, size, time }) => ({ type, size, time })),
        }
      },
    })
    window.loadFile(p.join(__dirname, 'index.html'))
    desktop()
    pc.start()
    setInterval(() => {
      if (tray && (drive.active() || storage.busy() || trayMenu?.getMenuItemById('stop-transfer')?.enabled))
        trayStatus()
    }, 1200)
    if (win && drive.nativeRoot.enabled()) drive.nativeRoot.track().catch((e) => notify({ error: e.message }))
    drive.expireNames()
    setInterval(drive.expireNames, 3600000)
    if (win)
      setInterval(() => {
        if (!quitting && !storage.busy() && powerMonitor.getSystemIdleState(1) !== 'locked')
          drive.nativeRoot.track(access.busy).catch((e) => notify({ error: e.message }))
      }, 3000)
    let tipTime = 0
    setInterval(() => {
      if (tray && Date.now() - tipTime >= (settings().trayRate || 5) * 1000) {
        tipTime = Date.now()
        trayStatus()
      }
    }, 1000)
    sampleSpace()
    setInterval(sampleSpace, 60000)
    setInterval(monitorSpace, 60000)
    setInterval(
      () =>
        pc
          .tick(pending.size > 0 || storage.busy() || drive.active())
          .catch((e) => notify({ error: e.message })),
      60000
    )
    powerMonitor.on('resume', () => storage.online(true))
    powerMonitor.on('suspend', () => storage.online(false))
    for (const j of db.list('intents')) {
      if (!j.volume || native.volume(j.source) === j.volume)
        reconcileBin(j, j.source)
          .then(() => notify())
          .catch(() => {})
    }
    if (win) {
      const heartbeat = () => {
        if (!quitting && !pending.size && !access.busy())
          storage.pulse().catch((e) => notify({ error: e.message }))
      }
      heartbeat()
      setInterval(heartbeat, 10000)
    }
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
  let closing = false
  app.on('before-quit', async (e) => {
    if (quitting) return
    e.preventDefault()
    if (closing) return
    if (access.busy() || drive.active() || storage.busy() || studioWorker) {
      updates.cancel()
      show('Cloud Drive')
      notify({ error: 'Finish or stop the active cloud operation before quitting.' })
      return
    }
    closing = true
    try {
      if (updates.pending() && pending.size) throw Error('Finish active work before updating.')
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
      await drive.nativeRoot.close()
      await updates.launch()
      popup?.dismiss()
      pc.close()
      quitting = true
      app.quit()
    } catch (err) {
      show('Cloud Drive')
      notify({ error: err.message })
    } finally {
      closing = false
      if (!quitting) updates.cancel()
    }
  })
}
