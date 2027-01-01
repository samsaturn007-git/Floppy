const fs = require('fs'),
  p = require('path'),
  os = require('os')
const { check, uid, reviewedFile, free, publish } = require('./files')
const care = require('./care')
const { protect } = require('./scope')
const win = process.platform === 'win32'
function desktop({ electron, ps, settings, run, db, root, assets, window, show, notify, recycle, ring }) {
  const { powerMonitor, powerSaveBlocker, globalShortcut, clipboard, shell } = electron
  const maintenance = require('./maintenance')
  const startup = maintenance.startup({
    db,
    root,
    directory: () => ps('startupDirectory'),
    owner: async (path) => (await ps('ownedShortcut', { path })) === 'True',
    move: (source, target, hash) => ps('moveShortcut', { source, target, hash }),
  })
  let processPin = '',
    samples = [],
    screens
  const inbox = require('./inbox')(undefined, (token) => notify({ mailExpired: token }))
  const clips = require('./privacy').history()
  let registered,
    locked = false,
    sampling,
    last,
    readSequence,
    awake,
    release,
    reviewing = false
  const actions = {
    storageReview: 'ms-settings:storagerecommendations',
    windowsHistory: 'ms-settings:windowsupdate-history',
    repairApps: 'ms-settings:appsfeatures',
    features: 'ms-settings:optionalfeatures',
    defaults: 'ms-settings:defaultapps',
    privacyaccountinfo: 'ms-settings:privacy-accountinfo',
    privacyactivityhistory: 'ms-settings:privacy-activityhistory',
    privacycontacts: 'ms-settings:privacy-contacts',
    privacycalendar: 'ms-settings:privacy-calendar',
    privacyemail: 'ms-settings:privacy-email',
    privacyautomaticfiledownloads: 'ms-settings:privacy-automaticfiledownloads',
    privacydocuments: 'ms-settings:privacy-documents',
    privacypictures: 'ms-settings:privacy-pictures',
    privacyvideos: 'ms-settings:privacy-videos',

    security: 'windowsdefender://threat',
    startup: 'ms-settings:startupapps',
    updates: 'ms-windows-store://downloadsandupdates',
    delivery: 'ms-settings:delivery-optimization',
    storage: 'ms-settings:storagesense',
    search: 'ms-settings:search',
    snip: 'ms-screenclip:',
    theme: 'ms-settings:personalization-colors',
    mail: 'mailto:',
    privacy: 'ms-settings:privacy',
    windowsClipboard: 'ms-settings:clipboard',
    camera: 'ms-settings:privacy-webcam',
    microphone: 'ms-settings:privacy-microphone',
    location: 'ms-settings:privacy-location',
    diagnostics: 'ms-settings:privacy-feedback',
    filesystem: 'ms-settings:privacy-broadfilesystemaccess',
    notifications: 'ms-settings:notifications',
    troubleshooting: 'ms-settings:troubleshoot',
    backup: 'ms-settings:backup',
    optionalUpdates: 'ms-settings:windowsupdate-optionalupdates',
    power: 'ms-settings:powersleep',
  }
  function stopAwake() {
    clearTimeout(release)
    if (awake != null && powerSaveBlocker.isStarted(awake)) powerSaveBlocker.stop(awake)
    awake = undefined
  }
  const covers = new Set()
  let coverTimer
  function dismiss() {
    clearTimeout(coverTimer)
    const open = [...covers]
    covers.clear()
    for (const view of open) if (!view.isDestroyed()) view.destroy()
  }
  let compact
  async function health({ pin, compact = false } = {}) {
    check(!locked)
    if (typeof pin === 'string' && pin.length <= 256) processPin = pin
    const snapshot = {
      total: os.totalmem(),
      available: os.freemem(),
      ...(win ? JSON.parse(await ps('health', { pin: processPin, compact })) : {}),
    }
    check(!locked)
    samples.push({
      time: Date.now(),
      cpu: snapshot.cpu,
      available: snapshot.available,
      network: snapshot.network,
      disk: snapshot.disk,
    })
    samples = samples.slice(-60)
    return { ...snapshot, samples, pin: processPin }
  }
  async function widget() {
    check(!locked)
    if (compact && !compact.isDestroyed()) {
      compact.show()
      return
    }
    const view = new electron.BrowserWindow({
      width: 340,
      height: 226,
      frame: false,
      show: false,
      alwaysOnTop: true,
      resizable: false,
      maximizable: false,
      fullscreenable: false,
      webPreferences: {
        preload: p.join(__dirname, 'widget.js'),
        sandbox: true,
        contextIsolation: true,
        nodeIntegration: false,
      },
    })
    compact = view
    view.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
    view.webContents.on('will-navigate', (e) => e.preventDefault())
    let timer
    view.on('closed', () => {
      clearTimeout(timer)
      if (compact === view) compact = null
    })
    const live = () => compact === view && !locked && !view.isDestroyed()
    const sample = async () => {
      if (!live()) return
      if (view.isVisible() && !view.isMinimized()) {
        const reading = await health().catch(() => ({ error: true }))
        const v = db.get('volumes', settings().pinnedDisk || '') || db.list('volumes')[0]
        let free
        try {
          if (v && require('./native').volume(v.path) === v.id) {
            const s = fs.statfsSync(v.path)
            free = s.bavail * s.bsize
          }
        } catch {}
        if (live())
          view.webContents.send('reading', {
            theme: settings().theme,
            lightTheme: settings().lightTheme,
            darkTheme: settings().darkTheme,
            cpu: reading.cpu,
            available: reading.available,
            network: reading.network,
            disk: reading.disk,
            error: reading.error,
            free,
            name: v?.name,
            count: db.list('uploads').length + db.list('transfers').length,
          })
      }
      if (live()) timer = setTimeout(sample, 10000)
    }
    await view.loadFile(p.join(__dirname, 'widget.html'))
    if (live()) {
      view.show()
      await sample()
    }
  }
  function clear() {
    compact?.destroy()
    dismiss()
    locked = true
    clips.reset()
    inbox.clear()
    processPin = ''
    samples = []
    screens = null
    last = null
    stopAwake()
    window().setAlwaysOnTop(false)
    if (window().isFullScreen()) window().setFullScreen(false)
    notify({ locked: true })
  }
  let readingSelection = false
  async function launch() {
    if (locked || readingSelection) return
    const action = settings().shortcutAction || (settings().hotkey ? 'Commands' : 'Action Ring')
    if (action === 'Action Ring') return ring().catch((e) => notify({ error: e.message }))
    if (action === 'Starter') return show('Starter')
    if (action !== 'Explorer selection' || !win) {
      show()
      notify({ palette: true })
      return
    }
    readingSelection = true
    try {
      const user = require('./assets/koffi').load('user32.dll')
      const foreground = user.func('intptr_t GetForegroundWindow()')
      const handle = Number(foreground())
      if (!handle) return
      const paths = JSON.parse(await ps('selectedInExplorer', { handle }))
      if (locked || Number(foreground()) !== handle) return
      check(Array.isArray(paths) && paths.length <= 20, 'Choose up to 20 local items.')
      if (!paths.length) {
        show('Starter')
        notify({ quickSelection: { files: [] } })
        return
      }
      const selection = await run('selection', { paths, quick: true })
      if (!locked && Number(foreground()) === handle) {
        show()
        notify({ quickSelection: selection })
      }
    } catch (e) {
      if (!locked) {
        show()
        notify({ error: e.message })
      }
    } finally {
      readingSelection = false
    }
  }
  function hotkey(key) {
    check(['Off', 'Ctrl+Shift+Space', 'Ctrl+Alt+F', 'Ctrl+Alt+P'].includes(key))
    if (key === registered) return
    if (key !== 'Off')
      check(globalShortcut.register(key, launch), 'Shortcut unavailable. Choose another combination.')
    if (registered) globalShortcut.unregister(registered)
    registered = key === 'Off' ? null : key
  }
  function watch(enabled) {
    clearInterval(sampling)
    readSequence = undefined
    clips.set(enabled && win)
    if (!enabled || !win) return
    const ffi = require('./assets/koffi'),
      user = ffi.load('user32.dll')
    const sequence = user.func('uint32_t GetClipboardSequenceNumber()')
    const owner = user.func('void *GetClipboardOwner()')
    const processOf = user.func('uint32_t GetWindowThreadProcessId(void *, _Out_ uint32_t *)')
    const kernel = ffi.load('kernel32.dll')
    const open = kernel.func('void *OpenProcess(uint32_t,int,uint32_t)')
    const close = kernel.func('int CloseHandle(void *)')
    const name = kernel.func('int QueryFullProcessImageNameW(void *, uint32_t, void *, _Inout_ uint32_t *)')
    const format = user.func('uint32_t RegisterClipboardFormatW(str16)')
    const available = user.func('int IsClipboardFormatAvailable(uint32_t)')
    const skip = [
      'ExcludeClipboardContentFromMonitorProcessing',
      'CanIncludeInClipboardHistory',
      'CanUploadToCloudClipboard',
      'Clipboard Viewer Ignore',
      'Password',
    ].map((x) => format(x))
    readSequence = sequence
    last = sequence()
    sampling = setInterval(() => {
      const id = sequence()
      if (locked || clips.list().paused) {
        last = id
        return
      }
      if (!id || id === last) return
      last = id
      try {
        const pid = [0],
          hwnd = owner()
        if (!hwnd || !processOf(hwnd, pid) || pid[0] === process.pid || skip.some((x) => available(x))) return
        const processHandle = open(0x1000, 0, pid[0])
        if (!processHandle) return
        const buf = Buffer.alloc(65536),
          length = [32768]
        try {
          if (!name(processHandle, 0, buf, length)) return
        } finally {
          close(processHandle)
        }
        const app = p.basename(buf.toString('utf16le', 0, length[0] * 2)).toLowerCase()
        if (
          /pass|vault|keeper|auth|secure|wallet|bitwarden|lastpass/.test(app) ||
          (settings().clipExcluded || []).includes(app)
        )
          return
        const formats = clipboard.availableFormats()
        if (!formats.includes('text/plain')) return
        const text = clipboard.readText()
        if (sequence() === id) clips.record(text, formats)
      } catch {
        clips.reset()
      }
    }, 800)
  }
  async function inspect(level) {
    check(
      win && !reviewing && ['Narrow', 'Standard', 'Advanced'].includes(level),
      'Review is unavailable or still running.'
    )
    reviewing = true
    try {
      const processes = JSON.parse(await ps('processes'))
      const rows = await run('careReview', { roots: care.inventory(), processes, level })
      const rule = db.get('care', 'rule')
      if (rule?.enabled) db.put('care', { ...rule, next: Date.now() + 86400000 })
      const bytes = rows.filter((x) => x.status === 'Review cache').reduce((s, x) => s + x.bytes, 0)
      db.put('care', { id: 'last', time: Date.now(), bytes, level, count: rows.length })
      return rows
    } finally {
      reviewing = false
    }
  }
  async function cache({ path, items }) {
    const entry = care.inventory().find((x) => x.path === path)
    check(
      entry?.review && care.decision(entry, JSON.parse(await ps('processes'))) === 'Review cache',
      'Close the app and review this profile again.'
    )
    const files = await run('careFiles', { entry })
    if (!items) return files
    check(items.length <= 20, 'Review up to 20 entries.')
    for (const x of items) {
      check(
        files.some((f) => f.path === x.path && f.identity === x.identity),
        'Review changed files again.'
      )
      check(
        care.decision(entry, JSON.parse(await ps('processes'))) === 'Review cache',
        'Application restarted. Remaining files kept.'
      )
      await recycle(x.path, undefined, x.identity)
    }
  }
  async function zipFiles({ items, folder }) {
    check(
      items.length &&
        items.length <= 100 &&
        new Set(items.map((x) => p.basename(x.path).toLowerCase())).size === items.length,
      'Choose up to 100 distinct file names.'
    )
    protect(folder, db, root)
    const validate = () =>
      items.forEach((x) => {
        protect(x.path, db, root)
        check(x.identity && reviewedFile(x.path, x.identity) === x.identity)
      })
    validate()
    const tmp = p.join(folder, '.floppy-' + uid() + '.part')
    try {
      await ps('zipFiles', { paths: items.map((x) => x.path), output: tmp })
      validate()
      const receipt = await run('trashCheck', { path: tmp })
      const target = publish(tmp, free(p.join(folder, 'Floppy files.zip')))
      return db.put('activity', { ...receipt, type: 'ZIP', source: items[0].path, target })
    } finally {
      fs.rmSync(tmp, { force: true })
    }
  }
  return {
    hotkey,
    watch,
    close() {
      compact?.destroy()
      dismiss()
      inbox.clear()
      stopAwake()
    },
    start() {
      if (win) {
        electron.screen.on('display-removed', dismiss)
        electron.screen.on('display-metrics-changed', dismiss)
        powerMonitor.on('lock-screen', clear)
        powerMonitor.on('suspend', clear)
        powerMonitor.on('unlock-screen', () => {
          locked = false
          watch(settings().clips)
        })
        powerMonitor.on('resume', () => {
          locked = powerMonitor.getSystemIdleState(1) === 'locked'
          watch(settings().clips)
        })
        powerMonitor.on('on-battery', stopAwake)
        watch(settings().clips)
        try {
          hotkey(settings().hotkey || 'Ctrl+Shift+Space')
        } catch (e) {
          notify({ error: e.message })
        }
      }
    },
    async tick(busy) {
      if (!win) return
      const rule = db.get('care', 'rule')
      if (
        care.due(rule, Date.now(), {
          idle: powerMonitor.getSystemIdleTime(),
          battery: powerMonitor.isOnBatteryPower(),
          locked,
          busy: busy || reviewing || window().isFocused(),
        })
      ) {
        const energy = await ps('powerPolicy').catch(() => 'Unknown')
        if (
          !['Off', 'Disabled'].includes(energy) ||
          locked ||
          reviewing ||
          window().isFocused() ||
          db.get('care', 'rule')?.next !== rule.next ||
          !db.get('care', 'rule')?.enabled
        )
          return
        db.put('care', { ...rule, next: Date.now() + 86400000 })
        await inspect(rule.level)
        const result = db.get('care', 'last')
        db.put('activity', {
          id: uid(),
          time: result.time,
          type: 'Scheduled review',
          source: rule.level + ' · ' + result.count + ' locations · no removals',
          size: result.bytes,
        })
        notify()
        if (!locked && result.bytes > 0 && result.bytes >= (rule.threshold || 0)) {
          const note = new electron.Notification({
            title: 'PC care review ready',
            body: 'Cache usage reached your review threshold. No files were removed.',
          })
          note.on('click', () => show('PC care'))
          note.show()
        }
      }
    },
    actions: {
      async inbox(args) {
        check(!locked)
        const reply = await inbox.request(args)
        if (args.action === 'handoff') {
          check(!locked && window().isFocused(), 'Return to Floppy to open this destination.')
          await shell.openExternal(reply)
          return
        }
        return reply
      },
      zipFiles,
      cacheReview: cache,
      async displayCover({ clean }) {
        check(win && !locked && window().isFocused(), 'Choose this action on an unlocked Windows desktop.')
        dismiss()
        coverTimer = setTimeout(dismiss, 60000)
        try {
          for (const display of electron.screen.getAllDisplays()) {
            const view = new electron.BrowserWindow({
              ...display.bounds,
              show: false,
              frame: false,
              focusable: true,
              alwaysOnTop: true,
              transparent: true,
              skipTaskbar: true,
              resizable: false,
              backgroundColor: '#00000000',
              webPreferences: { sandbox: true, nodeIntegration: false, contextIsolation: true },
            })
            covers.add(view)
            view.on('closed', () => {
              if (covers.has(view)) dismiss()
            })
            view.webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
            view.webContents.on('will-navigate', (e) => e.preventDefault())
            await view.loadFile(p.join(__dirname, 'cover.html'), { hash: clean ? 'clean' : 'focus' })
            check(!locked && covers.has(view), 'Display layout changed.')
          }
          for (const view of covers) view.showInactive()
          ;[...covers][0]?.focus()
        } catch (e) {
          dismiss()
          throw e
        }
      },
      cover({ active }) {
        if (active) {
          check(!locked, 'Session locked.')
          if (window().isFullScreen()) return false
        }
        window().setFullScreen(!!active)
        return true
      },
      async applicationDetails({ name, publisher, version, path }) {
        check(win && !locked)
        const app = JSON.parse(await ps('apps')).find(
          (a) => a.name === name && a.publisher === publisher && a.version === version && a.path === path
        )
        check(app, 'The installation changed. Refresh Applications.')
        const roots = care.applicationRoots(app, care.inventory())
        const processes = JSON.parse(await ps('processes'))
        const rows = roots.length ? await run('careReview', { roots, processes, level: 'Standard' }) : []
        const detail = JSON.parse(await ps('appResources', { path: app.path }))
        check(!locked)
        return { ...detail, rows }
      },
      async beginRemoval({ name, publisher }) {
        check(win && !locked)
        const registered = JSON.parse(await ps('apps')).find(
          (x) => x.name === name && x.publisher === publisher
        )
        check(registered && !registered.running, 'Close the app and refresh Installed apps.')
        const item = { id: uid(), name, publisher, version: registered.version, time: Date.now() }
        await shell.openExternal('ms-settings:appsfeatures')
        return db.put('removal', item)
      },
      async checkRemoval({ id, discard }) {
        const item = db.get('removal', id)
        check(item)
        if (discard) return db.drop('removal', id)
        const apps = JSON.parse(await ps('apps'))
        const processes = JSON.parse(await ps('processes'))
        const evidence = care.residual(item, apps, processes)
        if (!evidence.owner) return { ...evidence, rows: [] }
        const roots = care.inventory().filter((x) => x.owner === evidence.owner && x.review)
        const rows = await run('careReview', { roots, processes, level: 'Standard' })
        return { ...evidence, rows }
      },
      careInventory: ({ level }) => inspect(level),
      async explainFile({ path, identity }) {
        check(!locked)
        protect(path, db, root)
        const file = require('./files').info(path)
        check(!identity || identity === file.identity, 'File changed. Review it again.')
        const [owner, processes] = win
          ? await Promise.all([
              ps('fileOwner', { path }).catch(() => ''),
              ps('processes')
                .then(JSON.parse)
                .catch(() => null),
            ])
          : ['', null]
        check(!locked && require('./files').info(path).identity === file.identity)
        return {
          ...file,
          owner: owner || 'Unknown',
          ...care.explain(path, win ? care.inventory() : [], processes),
        }
      },
      async availableUpdates() {
        check(win && !locked, 'Requires an unlocked Windows desktop.')
        if (settings().metered) check((await ps('metered')) === 'no', 'Waiting for an unmetered network.')
        const report = await ps('updates')
        check(!locked && report && report.length <= 128000, 'Update information unavailable.')
        return report.replace(/\u001b\[[0-9;?]*[a-z]/gi, '').replace(/[\x00-\x08\x0b\x0c\x0e-\x1f]/g, '')
      },
      async projectReview({ path }) {
        protect(path, db, root)
        return run('project', { path, processes: JSON.parse(await ps('processes')) })
      },
      startup(args) {
        check(win && !locked, 'Requires Windows.')
        return startup(args)
      },
      packageInventory() {
        check(win && !locked, 'Requires an unlocked Windows session.')
        return care.packages(db)
      },
      async startupImpact() {
        check(win && !locked, 'Requires an unlocked Windows session.')
        const rows = JSON.parse(await ps('startupImpact'))
        check(!locked)
        return { rows, summary: care.startupSummary(rows) }
      },
      browserProfiles() {
        check(win && !locked, 'Requires Windows.')
        return care.browserProfiles(db)
      },
      docker() {
        check(win && !locked, 'Requires Docker Desktop on Windows.')
        return maintenance.docker()
      },
      auditHistory(args) {
        check(!locked)
        return maintenance.reviewHistory({ ...args, db, root })
      },
      async capture({ id, folder }) {
        check(win && !locked, 'Requires an unlocked Windows desktop.')
        if (!id) {
          const sources = await electron.desktopCapturer.getSources({
            types: ['screen', 'window'],
            thumbnailSize: { width: 0, height: 0 },
          })
          check(!locked)
          screens = { expires: Date.now() + 60000, sources }
          return sources.map((x) => ({ name: x.name, id: x.id }))
        }
        const item = screens?.sources.find((x) => x.id === id)
        check(item && screens.expires > Date.now(), 'Refresh the list of screens.')
        screens = null
        protect(folder, db, root)
        const list = await electron.desktopCapturer.getSources({
          types: [id.startsWith('screen:') ? 'screen' : 'window'],
          thumbnailSize: { width: 3840, height: 2160 },
        })
        const selected = list.find((x) => x.id === id && x.name === item.name)
        check(!locked && selected && !selected.thumbnail.isEmpty(), 'Screen unavailable or changed.')
        const bytes = selected.thumbnail.toPNG()
        const { staged, write } = require('./files')
        protect(folder, db, root)
        return staged(
          free(p.join(folder, 'Capture.png')),
          (fd) => write(fd, bytes),
          require('node:crypto').hash('sha256', bytes)
        )
      },
      scheduleCare({ level, enabled, threshold = 0 }) {
        check(Number.isSafeInteger(threshold) && threshold >= 0, 'Enter a valid review threshold.')
        check(['Narrow', 'Standard', 'Advanced'].includes(level))
        return db.put('care', {
          id: 'rule',
          threshold,
          level,
          enabled: !!enabled,
          next: Date.now() + 86400000,
        })
      },
      health,
      widget,
      async repair({ name }) {
        check(
          win &&
            !locked &&
            ['DNS', 'Check image', 'Refresh icons', 'Verify system files', 'Scan component store'].includes(
              name
            )
        )
        const result = await ps('repair', { name })
        check(result === 'Completed', 'Windows did not confirm the action.')
        db.put('activity', {
          id: uid(),
          type: 'Windows maintenance',
          source: name,
          time: Date.now(),
          size: 0,
        })
      },
      clips({ action, id }) {
        check(!locked, 'Session locked.')
        if (action === 'pause' || action === 'clear') last = readSequence?.()
        return clips.act(action, id, (text) => clipboard.writeText(text))
      },
      outcomes(args) {
        check(!locked)
        return require('./pilot').outcomes(db, args, Date.now(), root)
      },
      pilot: (args) => require('./pilot').preview(db, args),
      async desktopAction({ name }) {
        check(!locked, 'Session locked.')
        if (name === 'tabs') return shell.showItemInFolder(p.join(assets, 'Floppy-Tabs', 'manifest.json'))
        if (name === 'awake') {
          check(!powerMonitor.isOnBatteryPower(), 'Connect power first.')
          stopAwake()
          awake = powerSaveBlocker.start('prevent-app-suspension')
          release = setTimeout(stopAwake, 900000)
          return
        }
        if (name === 'sleep') return stopAwake()
        check(win, 'Requires Windows.')
        if (name === 'taskManager') return ps('taskManager')
        if (name === 'optimize') return ps('optimize')
        if (Object.hasOwn(actions, name)) return shell.openExternal(actions[name])
        const user = require('./assets/koffi').load('user32.dll')
        if (name === 'lock') {
          check(user.func('int LockWorkStation()')())
          return
        }
        const press = user.func('void keybd_event(uint8_t,uint8_t,uint32_t,uintptr_t)')
        if (name === 'emoji' || name === 'overview') {
          check(window().isFocused())
          const key = name === 'emoji' ? 190 : 9
          press(91, 0, 1, 0)
          try {
            press(key, 0, 0, 0)
            press(key, 0, 2, 0)
          } finally {
            press(91, 0, 3, 0)
          }
          return
        }
        const key = { mute: 173, play: 179, next: 176, previous: 177 }[name]
        check(Number.isInteger(key))
        press(key, 0, 1, 0)
        press(key, 0, 3, 0)
      },
    },
  }
}
module.exports = desktop
