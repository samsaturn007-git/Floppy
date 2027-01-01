'use strict'
const $ = (s) => document.querySelector(s),
  main = $('main'),
  modal = $('dialog'),
  api = window.floppy
document.documentElement.classList.toggle('windows', !!api.windows)
const esc = (x) =>
  String(x ?? '').replace(
    /[&<>"']/g,
    (k) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[k]
  )
const bytes = (n) => {
  if (!n) return '0 B'
  const i = Math.max(0, Math.min(5, Math.floor(Math.log10(Math.abs(n)) / 3)))
  return +(n / 1000 ** i).toFixed(i === 0 ? 0 : 2) + ' ' + ['B', 'KB', 'MB', 'GB', 'TB', 'PB'][i]
}
const date = (ms) =>
  new Date(ms).toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' })
const base = (x) => x.split(/[\\/]/).filter(Boolean).pop() || x
const dir = (x) => x.slice(0, x.lastIndexOf(base(x)))
const icon = (name) => (name ? '<i data-lucide="' + name + '"></i>' : '')
const icons = () => lucide.createIcons()
const scenes = {
  Overview: 'house',
  'Space Map': 'grip',
  'Free Up Space': 'file-search',
  Organize: 'folder-cog',
  Sharing: 'share',
  'Cloud Drive': 'hard-drive',
  Activity: 'list-checks',
  'Recently Deleted': 'trash-2',
  Applications: 'layout-grid',
  Automations: 'activity',
  Agents: 'workflow',
  Settings: 'settings',
  Files: 'files',
  Studio: 'wand-sparkles',
  'PC care': 'heart-pulse',
  Starter: 'panels-top-left',
  Location: 'hard-drive',
}
let state,
  sys,
  page = 'Overview',
  locationItem,
  tab = 0,
  scanData,
  measurement,
  chart = [],
  stack = [],
  bubbleObserver,
  scanning = false,
  measuring = false
let next = 0,
  busy = false,
  progressLabel = '',
  toastTimer
const events = new Map()
function bind(fn) {
  const key = 'e' + ++next
  events.set(key, fn)
  return key
}
function sweep() {
  const live = new Set(
    [...document.querySelectorAll('[data-do],[data-change]')].map((x) => x.dataset.do || x.dataset.change)
  )
  for (const k of events.keys()) if (!live.has(k)) events.delete(k)
}
function btn(label, fn, ic = '', cls = '', off = false, title = '') {
  return (
    '<button class="' +
    cls +
    '" ' +
    (off ? 'disabled ' : '') +
    'data-do="' +
    bind(fn) +
    '" aria-label="' +
    esc(label || title) +
    '" title="' +
    esc(title || label) +
    '">' +
    icon(ic) +
    esc(label) +
    '</button>'
  )
}
const primary = (label, fn, ic, off) => btn(label, fn, ic, 'primary', off)
function select(values, current, fn, id = '') {
  return (
    '<select id="' +
    id +
    '" aria-label="' +
    esc(id ? id.replace(/([A-Z])/g, ' $1') : values.slice(0, 3).join(', ')) +
    '" data-change="' +
    bind((x) => fn(x.value)) +
    '">' +
    values.map((v) => '<option ' + (current === v ? 'selected' : '') + '>' + esc(v) + '</option>').join('') +
    '</select>'
  )
}
const toggle = (label, value, fn) =>
  '<label><input type="checkbox" ' +
  (value ? 'checked' : '') +
  ' data-change="' +
  bind((x) => fn(x.checked)) +
  '">' +
  esc(label) +
  '</label>'
const field = (label, id, value = '', type = 'text') =>
  '<label>' +
  esc(label) +
  ' <input type="' +
  type +
  '" id="' +
  id +
  '" value="' +
  esc(value) +
  '" autocomplete="off"></label>'
const val = (id) => $('#' + id)?.value.trim()
const line = (body, actions = '') =>
  '<div class="row line"><div class="grow">' + body + '</div>' + actions + '</div>'
const badge = (i) => '<span class="badge">' + icon(i) + '</span>'
const utilityHeading = (symbol, title) => '<h2 class="utilityHeading">' + icon(symbol) + esc(title) + '</h2>'
const feature = (i, title, body, actions = '') =>
  '<section class="card feature">' +
  badge(i) +
  '<div class="grow"><h2>' +
  esc(title) +
  '</h2><p>' +
  esc(body) +
  '</p>' +
  (actions ? '<div class="row wrap featureActions">' + actions + '</div>' : '') +
  '</div></section>'
const pathText = (path) => '<div class="path">' + esc(path) + '</div>'
function hero(title, sub = '', compact = false) {
  const name = locationItem?.type || page
  return (
    '<div class="hero' +
    (compact ? ' compact' : '') +
    '">' +
    (name === title
      ? ''
      : '<div class="crumb">' + icon(scenes[page]) + esc(name) + icon('chevron-right') + '</div>') +
    '<div class="row wrap"><h1 class="clip">' +
    esc(title) +
    '</h1>' +
    (sub ? '<span class="subtitle">' + sub + '</span>' : '') +
    '</div></div>'
  )
}
const bar = (pct, color) =>
  '<div class="meter"><i style="width:' +
  Math.min(100, Math.max(0, pct)) +
  '%;background:' +
  color +
  '"></i></div>'
const tabs = (names, current, fn) =>
  '<div class="tabs">' +
  names
    .map((n, i) =>
      btn(n, () => fn(i), '', i === current ? 'chosen' : '').replace(
        '<button ',
        '<button aria-pressed="' + (i === current) + '" '
      )
    )
    .join('') +
  '</div>'
function toast(text, err = false, persistent = false) {
  const f = $('footer')
  clearTimeout(toastTimer)
  delete f.dataset.scanNotice
  f.hidden = false
  f.innerHTML =
    '<div class="row"><div class="grow ' +
    (err ? 'error' : '') +
    '">' +
    esc(text) +
    '</div>' +
    btn(
      persistent ? 'Stop' : '',
      () => {
        f.hidden = true
        if (persistent) return call('cancel')
      },
      persistent ? 'square' : 'x',
      'flat'
    ) +
    '</div>'
  icons()
  if (!persistent) toastTimer = setTimeout(() => (f.hidden = true), err ? 12000 : 4800)
}
function fail(err) {
  const msg = err.message?.replace(/^Error invoking remote method 'call': Error: /, '') || String(err)
  if (modal.open) $('#problem').textContent = msg
  else toast(msg, true)
}
function closeDialog() {
  modal.close()
  modal.innerHTML = ''
  sweep()
}
modal.addEventListener('cancel', (event) => {
  event.preventDefault()
  closeDialog()
})
function panel(title, html, actions = '', width = 580) {
  modal.style.width = 'min(' + width + 'px,92vw)'
  modal.innerHTML =
    '<div class="row spaced"><h2 id="dialogTitle" tabindex="-1">' +
    esc(title) +
    '</h2>' +
    btn('', closeDialog, 'x', 'flat', false, 'Close') +
    '</div><div class="stack" style="margin-top:15px">' +
    html +
    '<div id="dialogSpeech" class="srOnly" role="status"></div><div class="error" role="alert" id="problem"></div></div>' +
    (actions ? '<div class="buttons">' + actions + '</div>' : '')
  modal.setAttribute('aria-labelledby', 'dialogTitle')
  if (!modal.open) modal.showModal()
  $('#dialogTitle').focus({ preventScroll: true })
  modal.scrollTop = 0
  icons()
  sweep()
}
function confirmAction(title, body, label, fn, danger = false) {
  panel(
    title,
    body,
    btn('Cancel', closeDialog) +
      btn(
        label,
        async () => {
          closeDialog()
          await fn()
        },
        '',
        danger ? 'danger' : 'primary'
      )
  )
}
const call = (action, args = {}) => api.call(action, args)
const pick = (type = 'folder', multiple = false, name, start) => call('pick', { type, multiple, name, start })
async function refresh() {
  state = await call('state')
}
async function setting(key, value) {
  if (key === 'exclude' || (key === 'snapshots' && !value)) snapshotEpoch++
  if (key === 'exclude' || key === 'duplicateSize' || (key === 'compareLocal' && !value)) {
    if (comparison) await stopComparison()
    if (scanData) delete scanData.matches
  }
  if (key === 'exclude') {
    if (activeScan) await controlScan('cancel', true)
    measurement = null
    chart = []
    stack = []
    await call('chartUpdate', { groups: {} })
  }
  state.settings = await call('settings', { [key]: value })
  appearance(state.settings)
}
async function perform(action, args = {}, message = 'Done', after) {
  if (busy) throw Error('Finish the current operation first.')
  busy = true
  closeDialog()
  toast('Working…', false, true)
  try {
    const result = await call(action, args)
    await refresh()
    $('footer').hidden = true
    if (message) toast(message)
    if (after) await after(result)
    else render()
    return result
  } finally {
    busy = false
    if ($('footer button')?.textContent === 'Stop') $('footer').hidden = true
  }
}
document.addEventListener('click', (e) => {
  const b = e.target.closest('[data-do]')
  if (b && !b.disabled)
    Promise.resolve()
      .then(() => events.get(b.dataset.do)?.(e))
      .catch(fail)
})
document.addEventListener('change', (e) => {
  const k = e.target.dataset.change
  if (k)
    Promise.resolve()
      .then(() => events.get(k)?.(e.target))
      .catch(fail)
})
window.addEventListener('unhandledrejection', (e) => fail(e.reason))
async function explorerSelection() {
  const selection = await call('explorerSelection')
  if (!selection) return
  if (modal.open || busy) throw Error('Finish this review before sending another selection from Explorer.')
  if (selection.quick) return showShellSelection(selection)
  organizePanel(selection.files, undefined, undefined, selection.folder)
}
let releaseStatus = {}
api.on((m) => {
  if (m.release) {
    releaseStatus = m.release
    if (state && $('aside nav')) {
      sidebar()
      icons()
      if (m.release.available && !m.release.busy) announce('A Floppy update is available.')
    }
    return
  }
  if (m.scanMeter) reportScan(m.scanMeter)
  if (m.comparison && comparison) {
    const r = m.comparison
    comparison.progress =
      r.label === 'Comparing files'
        ? 'Comparing ' + bytes(r.done) + ' of ' + bytes(r.total)
        : 'Verifying matches…'
    if ($('#comparisonText')) $('#comparisonText').textContent = comparison.progress
  }
  if (m.signIn) signInProgress(m.signIn)
  if (m.shortcut) {
    if (modal.open || busy) fail(Error('Finish the current review before opening a shortcut.'))
    else Promise.resolve(runShortcut(m.shortcut)).catch(fail)
  }
  if (m.closeRequested) {
    leaveWork(true)
      .then(() => call('hideWindow'))
      .catch(fail)
    return
  }
  if (m.room) showPlan(m.room).catch(fail)
  if (m.quickSelection) {
    if (modal.open || busy) fail(Error('Finish the open review first.'))
    else showShellSelection(m.quickSelection)
  }
  if (m.palette && !busy && !modal.open) palette()
  if (m.mailExpired && modal.querySelector('[data-mail]')?.dataset.mail === m.mailExpired) {
    closeDialog()
    toast('Mailbox disconnected. Reconnect to review headers.')
  }
  if (m.locked) {
    copiedFiles = []
    closeDialog()
    if (page === 'Starter') render()
  }
  if (m.explorer) explorerSelection().catch(fail)
  if (m.paths && (modal.open || busy)) fail(Error('Finish the current review before adding files.'))
  if (m.paths && !modal.open && !busy)
    call('selection', { paths: m.paths, quick: true }).then(showShellSelection).catch(fail)
  if (m.page) navigate(m.page)
  if (m.error) fail(Error(m.error))
  if (m.changed) cloud = null
  if (m.changed)
    refresh().then(() => {
      if (!modal.open && ['Cloud Drive', 'Activity', 'Automations', 'Agents'].includes(page)) render()
    })
  if (m.progress && busy && m.progress.label !== 'Measuring') {
    const { done, total, label } = m.progress
    toast(label + '  ' + bytes(done) + ' of ' + bytes(total), false, true)
  }
})
function sidebar() {
  const top = $('aside nav')?.scrollTop || 0
  const expanded = $('aside details')?.open ?? true
  const item = (name, label = name, loc) =>
    '<button class="' +
    (page === name && (!loc || loc.path === locationItem?.path) ? 'selected' : '') +
    '" data-do="' +
    bind(() => navigate(name, loc)) +
    '">' +
    icon(loc?.type === 'Vault' ? 'lock' : scenes[name]) +
    '<span class="clip">' +
    esc(label) +
    '</span></button>'
  const group = (heading, ...names) => '<h4>' + heading + '</h4>' + names.map((n) => item(n)).join('')
  $('aside').innerHTML =
    '<h1><span class="bird" aria-hidden="true"></span>Floppy</h1>' +
    btn(
      'Menu',
      () =>
        panel(
          'Go to',
          btn('Explore Floppy', exploreFloppy, 'search') +
            Object.keys(scenes)
              .filter((x) => x !== 'Location')
              .map((x) => btn(x, () => navigate(x), scenes[x]))
              .join('') +
            disks
              .map((v) => btn(v.name + ' · ' + bytes(v.free) + ' free', () => selectDisk(v), 'hard-drive'))
              .join('') +
            state.locations.map((loc) => btn(loc.name, () => navigate('Location', loc), 'folder')).join('') +
            btn('Connect a Drive…', connect, 'circle-plus')
        ),
      'menu',
      'compactMenu'
    ) +
    '<span class="currentPage">' +
    esc(page) +
    '</span><nav aria-label="Workspaces">' +
    btn('Explore Floppy', exploreFloppy, 'search', 'exploreButton', false, 'Explore Floppy · Ctrl+Shift+K') +
    item('Overview') +
    item('Free Up Space') +
    item('Files') +
    item('Cloud Drive') +
    item('Activity') +
    '<details open><summary>This PC</summary>' +
    disks
      .map((v) => btn(v.name + ' · ' + bytes(v.free) + ' free', () => selectDisk(v), 'hard-drive'))
      .join('') +
    state.locations.map((loc) => item('Location', loc.name, loc)).join('') +
    btn('Connect a Drive…', connect, 'circle-plus', 'connect') +
    '</details>' +
    group('Review', 'Space Map', 'Organize', 'Sharing', 'Recently Deleted') +
    group('Tools', 'Starter', 'Studio', 'PC care', 'Applications', 'Automations', 'Agents') +
    '</nav>' +
    (releaseStatus.label
      ? btn(releaseStatus.label, () => call('reviewUpdate'), 'download', 'releaseButton', releaseStatus.busy)
      : '') +
    '<div class="row bottom"><div class="grow">' +
    item('Settings') +
    '</div>' +
    btn('', help, 'circle-help', 'flat', false, 'Help').replace('class="flat"', 'style="width:28px"') +
    '</div>'
  $('aside details').open = expanded
  $('aside nav').scrollTop = top
}
async function navigate(name, loc) {
  if (name !== page || locationItem !== loc) await leaveWork(false, name, loc)
  if (name === 'Settings' && page !== 'Settings') settingsReturn = { page, loc: locationItem }
  closeDialog()
  page = name
  locationItem = loc
  stack = []
  resetBrowser()
  if (activeScan && (activeScan.drive ? activeScan.path === loc?.path : filePages.includes(page)))
    activeScan.background = false
  if (['Files', 'Organize', 'Free Up Space'].includes(page) && scanData)
    selected = new Set(scanData.items.filter((x) => x.selected))
  main.scrollTop = 0
  await refresh()
  if (
    page === 'Location' &&
    locationItem === loc &&
    loc.type !== 'Vault' &&
    !(activeScan?.drive && activeScan.path === loc.path)
  ) {
    if (recentDrive?.path === loc.path) {
      driveData = recentDrive.data
      recentDrive = null
      render()
      return
    }
    return scanFolder(loc.path, true)
  }
  render()
}
function render() {
  appearance(state.settings)
  bubbleObserver?.disconnect()
  const changed = main.dataset.page !== page
  main.dataset.page = page
  sidebar()
  main.innerHTML = {
    Overview: overview,
    Files: fileBrowser,
    Studio: studioPage,
    Starter: starterPage,
    'PC care': carePage,
    'Space Map': spaceMap,
    'Free Up Space': fileBrowser,
    Organize: fileBrowser,
    Location: locationPage,
    Activity: historyPage,
    'Recently Deleted': historyPage,
    Sharing: sharing,
    'Cloud Drive': cloudPage,
    Automations: automations,
    Agents: agents,
    Applications: applications,
    Settings: settingsPage,
  }[page]()
  icons()
  sweep()
  backgroundStatus()
  if (page === 'Space Map') drawBubbles()
  if (page === 'Overview') {
    const hole = $('.hole')
    if (hole) {
      const original = hole.innerHTML
      ringKeys($('.donut'), chart, original)
      for (const button of main.querySelectorAll('[data-slice]')) {
        const slice = chart[Number(button.dataset.slice)]
        const show = () => {
          hole.innerHTML = '<b>' + bytes(slice.size) + '</b><small>' + esc(slice.name) + '</small>'
        }
        const restore = () => {
          hole.innerHTML = original
        }
        button.onmouseenter = button.onfocus = show
        button.onmouseleave = button.onblur = restore
      }
    }
  }
  if ($('#rows')) filterRows()
  $('aside button.selected')?.setAttribute('aria-current', 'page')
  main.setAttribute('aria-label', page)
  if (changed) {
    $('aside nav .selected')?.scrollIntoView({ block: 'nearest' })
    if (page === 'Settings')
      announce('Settings. ' + settingsTab + '. Choose Done or press Control left bracket to return.')
    if (!state.settings.reduceMotion && !matchMedia('(prefers-reduced-motion: reduce)').matches)
      main.firstElementChild?.animate(
        [
          { opacity: 0.82, transform: 'translateY(4px)' },
          { opacity: 1, transform: 'translateY(0)' },
        ],
        { duration: 155, easing: 'cubic-bezier(.16,1,.3,1)' }
      )
  }
}
async function measure() {
  if (measuring) return
  measuring = true
  const request = ++diskRequest,
    epoch = snapshotEpoch
  try {
    sys = await call('system')
    if (request !== diskRequest) return
    const result = await call('disk', { path: sys.volume, request })
    if (request !== diskRequest) return
    measurement = result
    saveInventory('disk', measurement, epoch)
    chartFromDisk()
  } catch (err) {
    if (request === diskRequest) throw err
  } finally {
    if (request === diskRequest) measuring = false
    if (['Overview', 'Space Map'].includes(page)) render()
  }
}
function chartFromDisk() {
  const used = sys.total - sys.free
  chart = Object.entries(measurement.groups)
    .map(([name, size]) => ({ name, size, folder: true }))
    .sort((a, b) => b.size - a.size)
  chart.push({ name: 'Unmeasured', size: Math.max(0, used - measurement.total) })
  measurement.time = measurement.savedAt
    ? 'Saved ' + new Date(measurement.savedAt).toLocaleDateString()
    : new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
  call('chartUpdate', { groups: measurement.groups }).catch(fail)
}
const glyphs = {
  Developer: 'code-xml',
  'Home files': 'house',
  'System & Library': 'settings',
  Applications: 'layout-grid',
  'App data': 'hard-drive',
  'Recycle Bin': 'trash-2',
  'App containers': 'package',
  Media: 'images',
  'Caches & temp': 'history',
  Unmeasured: 'hard-drive',
}
const color = (x, i) => storageColor(x.group || x.name, i)
function coverage() {
  panel(
    'Scan coverage',
    '<p>Allocated sizes are estimates. Hard links count once. Protected folders, vaults, known sync folders and other volumes may be skipped. Unmeasured space may include inaccessible system data.</p>' +
      line('Skipped entries', String(measurement?.skipped ?? '—')) +
      line('Measured', bytes(measurement?.total)) +
      line('Used', bytes(sys.total - sys.free)) +
      pathText(sys.volume),
    primary(
      'Rescan',
      () => {
        closeDialog()
        return measure()
      },
      'refresh-cw'
    )
  )
}
function overview() {
  const used = sys.total - sys.free,
    pct = sys.total ? (100 * used) / sys.total : 0
  let angle = 0
  const pieces = chart.filter((x) => x.size),
    total = pieces.reduce((s, x) => s + x.size, 0)
  const gradient = pieces
    .map((x, i) => {
      const start = angle
      angle += (x.size / total) * 360
      return (
        color(x, i) +
        ' ' +
        start +
        'deg ' +
        Math.max(start, angle - 0.95) +
        'deg,var(--card) 0 ' +
        angle +
        'deg'
      )
    })
    .join(',')
  // Folder allocation may exceed physical usage. Keep the free-space meter honest.
  const segments = total && total === used ? pieces : [{ name: 'In use', size: used }]
  const allocation = segments
    .map(
      (x, i) =>
        '<i title="' +
        esc(x.name) +
        ' · ' +
        bytes(x.size) +
        '" style="width:' +
        (100 * x.size) / (sys.total || 1) +
        '%;background:' +
        color(x, i) +
        '"></i>'
    )
    .join('')
  const disk =
    '<div class="row wrap spaced diskTitle"><h1 class="clip">' +
    esc(sys.name) +
    '</h1>' +
    '<div class="row gap">' +
    btn('Refresh scans', refreshScans, 'refresh-cw', '', scanning || measuring) +
    btn('Review plan', showPlan, 'list-checks') +
    btn('Commands', palette, 'search', '', false, 'Commands · Ctrl+Shift+P') +
    '</div></div><section class="card driveOverview"><div class="row wrap spaced">' +
    '<div class="row freeSpace"><span class="capacity">' +
    bytes(sys.free) +
    '</span>free of ' +
    bytes(sys.total) +
    '</div><div class="row wrap gap">' +
    btn('Choose Folder…', chooseScan, 'folder-open') +
    (activeScan && !activeScan.drive
      ? btn(activeScan.paused ? 'Scan paused' : 'Scanning…', () => navigate('Free Up Space'), 'scan', 'tint')
      : btn(
          'Quick Scan',
          quickScan,
          'scan',
          'primary',
          false,
          'Scan accessible personal folders on this PC'
        )) +
    '</div></div><div class="allocation" role="img" aria-label="' +
    esc(bytes(used) + ' used, ' + bytes(sys.free) + ' free') +
    '">' +
    allocation +
    '</div><div class="row wrap spaced diskKey"><span>' +
    bytes(used) +
    ' in use · ' +
    Math.round(pct) +
    '% used</span>' +
    btn('Storage Settings', () => call('storage'), 'external-link', 'link') +
    '</div></section>'
  const specs =
    '<div class="row specs small"><span class="row cpu clip" title="' +
    esc(sys.cpu) +
    '">' +
    icon('cpu') +
    '<span class="clip">' +
    esc(sys.cpu) +
    '</span></span><span class="row">' +
    icon('memory-stick') +
    Math.round(sys.ram / 2 ** 30) +
    ' GB memory</span><span class="row">' +
    icon('monitor') +
    esc(sys.os) +
    '</span></div>'
  const head =
    '<div class="row wrap spaced chartHead">' +
    tabs(['Disk usage', 'Scan details', 'Suggestions'], tab, (i) => {
      tab = i
      render()
    }) +
    '<div class="row gap small">' +
    btn('Scan coverage', coverage, 'chart-pie', 'link') +
    esc(measuring ? 'Measuring…' : measurement?.time) +
    btn('', measure, 'rotate-cw', 'flat', measuring, 'Rescan') +
    '</div></div>'
  const diskFill = 'var(--main) ' + Math.max(0, Math.min(100, pct)) + '%,var(--edge) 0'
  const usage =
    '<div class="card usage ' +
    (state.settings.diskChart === 'Bars' && chart.length ? 'bars' : '') +
    '"><button aria-label="Disk usage. Use arrows to select a category or press Enter to open Space Map" class="donut" data-do="' +
    bind(() => navigate('Space Map')) +
    '" style="background:' +
    'conic-gradient(' +
    (gradient || diskFill) +
    ')' +
    '"><span class="hole">' +
    icon('hard-drive') +
    '<b>' +
    bytes(used) +
    '</b><small>Used space</small><small class="green"><strong>Space Map ↗</strong></small></span></button><div class="legend" style="grid-template-rows:repeat(' +
    Math.max(1, Math.ceil(chart.length / 2)) +
    ',1fr)">' +
    (chart
      .map(
        (x, i) =>
          '<button data-slice="' +
          i +
          '" title="' +
          ((100 * x.size) / (total || 1)).toFixed(2) +
          '%" data-do="' +
          bind(() => explore(x)) +
          '"><span class="row"><i class="dot" style="background:' +
          color(x, i) +
          '"></i><span class="grow clip">' +
          esc(x.name) +
          '</span>' +
          bytes(x.size) +
          '</span>' +
          bar((100 * x.size) / (total || 1), color(x, i)) +
          '</button>'
      )
      .join('') ||
      '<div style="align-self:center"><h2>' +
        (measuring ? 'Measuring disk usage…' : 'Disk usage') +
        '</h2><p>Check how much space each folder uses.</p>' +
        primary('Measure now', measure, 'chart-pie', measuring) +
        '</div>') +
    '</div></div>'
  const details =
    '<div class="card indent">' +
    line(
      (scanData?.profile
        ? '<h3>Personal folders</h3>' + pathText(scanData.roots.map(base).join(' · '))
        : '<h3>Local folder</h3>' + pathText(scanData?.root || sys.downloads)) +
        (scanData ? bytes(scanData.total) + ' on disk' : 'Ready to scan'),
      btn('Choose…', chooseScan)
    ) +
    line(
      'Installed apps',
      btn('Applications', () => navigate('Applications'))
    ) +
    line(
      'Cloud Drive · ' + state.accounts.length + ' accounts',
      btn('Open', () => navigate('Cloud Drive'))
    ) +
    '</div>'
  const quick = (title, ic, key, fn) =>
    '<button class="card quickItem" data-do="' +
    bind(fn) +
    '"><span class="sticker">' +
    icon(ic) +
    '</span><div class="grow"><h3>' +
    title +
    '</h3><kbd>' +
    key +
    '</kbd></div>' +
    icon('chevron-right') +
    '</button>'
  return (
    '<div class="stack overview">' +
    disk +
    '<div class="stack" style="gap:9px">' +
    head +
    [usage, details, suggestions()][tab] +
    '</div><div class="stack" style="gap:10px"><div class="quick">' +
    quick('Copy files', 'folders', 'Ctrl U', chooseCopy) +
    quick('Connect a drive', 'plus', 'Ctrl K', connect) +
    quick('Restore files', 'history', 'Ctrl Shift R', restoreFiles) +
    '</div></div>' +
    specs +
    '</div>'
  )
}
function suggestions() {
  const items = scanData?.items || [],
    large = items.filter((x) => x.size >= 100e6),
    old = items.filter((x) => x.kind === 'Installers' && Date.now() - x.modified > 30 * 864e5)
  return (
    '<section class="card indent">' +
    (items.length
      ? [
          [large, 'Large files'],
          [old, 'Older installers'],
          [items.filter((x) => dir(x.path).replace(/[\\/]$/, '') === scanData.root), 'Organize loose files'],
        ]
          .map(([files, title], i) =>
            line(
              '<b>' +
                title +
                '</b> · ' +
                files.length +
                ' files · ' +
                bytes(files.reduce((s, x) => s + x.size, 0)),
              btn(
                'Review',
                async () => {
                  await navigate(i === 2 ? 'Organize' : 'Free Up Space')
                  subset = files
                  render()
                },
                '',
                '',
                !files.length
              )
            )
          )
          .join('')
      : line('Scan a folder to get suggestions.', primary('Scan Folder…', chooseScan))) +
    line(
      'Review large applications',
      btn('Applications', () => navigate('Applications'))
    ) +
    '</section>'
  )
}
function level() {
  return stack.at(-1) || { name: sys.name, size: sys.total - sys.free, items: chart }
}
let mapLoading = false
async function explore(x) {
  if (x.name === 'Unmeasured' && !x.path) return coverage()
  if (x.path && !x.folder) return call('reveal', x)
  if (page !== 'Space Map') await navigate('Space Map')
  const request = ++folderRequest,
    prior = stack
  mapLoading = !!x.path
  try {
    const items =
      x.children ||
      (x.path
        ? await call('drill', { ...x, request })
        : measurement.folders.filter((f) => f.group === x.name))
    if (page !== 'Space Map' || request !== folderRequest || prior !== stack) return
    stack.push({ ...x, items, previous: mapView() })
    render()
  } catch (err) {
    if (request === folderRequest) throw err
  } finally {
    if (request === folderRequest) mapLoading = false
  }
}
function mapView() {
  return {
    query: $('#mapFilter')?.value || '',
    scroll: $('#categories')?.parentElement.scrollTop || 0,
    chart: $('#bubbles')?.scrollTop || 0,
  }
}
function restoreMap(view) {
  render()
  if (!view) return
  $('#mapFilter').value = view.query
  $('#mapFilter').oninput()
  $('#categories').parentElement.scrollTop = view.scroll
  $('#bubbles').scrollTop = view.chart
}
function spaceMap() {
  const l = level()
  return (
    '<div class="map"><div class="row">' +
    (stack.length
      ? btn(
          '',
          () => {
            restoreMap(stack.pop().previous)
          },
          'arrow-left',
          '',
          false,
          'Back'
        )
      : icon('hard-drive')) +
    '<h2 class="clip grow">' +
    esc(l.name) +
    '</h2><input type="search" id="mapFilter" placeholder="Filter this level" style="min-width:80px;width:18%">' +
    select(
      ['Bubbles', 'Treemap', 'Ring', 'Bars', 'List'],
      mapMode,
      (v) => {
        mapMode = v
        setting('mapMode', v).catch(fail)
        restoreMap(mapView())
      },
      'mapMode'
    ) +
    btn('Scan coverage', coverage, 'chart-pie', 'link') +
    btn(
      measuring ? 'Measuring…' : 'Rescan',
      () => {
        stack = []
        return measure()
      },
      'refresh-cw',
      '',
      measuring
    ) +
    '</div><div class="mapBody"><div class="space"><div class="indent"><strong>' +
    bytes(l.size) +
    '</strong> used<br><small>' +
    bytes(sys.free) +
    ' free of ' +
    bytes(sys.total) +
    '</small></div><div id="bubbles"></div><div class="caption small" id="mapCaption">Select an item to explore</div></div><div class="card scroll"><div class="row indent spaced"><b>' +
    (stack.length ? 'Locations' : 'Categories') +
    '</b>↓ Size</div><div id="categories"></div></div></div><small>Allocated space · Some files may share blocks.</small></div>'
  )
}
function drawBubbles() {
  const box = $('#bubbles'),
    l = level(),
    filter = $('#mapFilter')
  function draw() {
    const list = l.items.filter((x) => (x.path || x.name).toLowerCase().includes(filter.value.toLowerCase()))
    const w = box.clientWidth,
      h = box.clientHeight
    const label = (x) =>
      esc(
        (x.path || x.name) + ' · ' + bytes(x.size) + ' · ' + ((100 * x.size) / (l.size || 1)).toFixed(1) + '%'
      )
    $('#categories').innerHTML = list
      .map(
        (x, i) =>
          '<button title="' +
          label(x) +
          '" class="category" data-do="' +
          bind(() => explore(x)) +
          '"><span class="badge" style="color:' +
          color(x, i) +
          '">' +
          icon(glyphs[x.name] || (x.folder ? 'folder' : 'file')) +
          '</span><div class="grow"><div class="clip">' +
          esc(x.name) +
          '</div>' +
          bar((100 * x.size) / (l.size || 1), color(x, i)) +
          '</div><div style="text-align:right">' +
          bytes(x.size) +
          '<br><small>' +
          ((100 * x.size) / (l.size || 1)).toFixed(1) +
          '%</small></div></button>'
      )
      .join('')
    const shown = list.slice(0, 55)
    if (list.length > 55)
      shown.push({
        name: 'Other items',
        size: list.slice(55).reduce((s, x) => s + x.size, 0),
        folder: true,
        children: list.slice(55),
      })
    const circles = shown.filter((x) => x.size).map((x) => ({ r: Math.sqrt(x.size), item: x }))
    box.innerHTML = ''
    if (!circles.length) {
      icons()
      sweep()
      return
    }
    box.style.overflow = ['Bars', 'List'].includes(mapMode) ? 'auto' : 'hidden'
    if (mapMode === 'Ring') {
      let n = 0
      const total = circles.reduce((s, x) => s + x.item.size, 0)
      const segments = circles.map(({ item }, i) => {
        const start = n
        n += (item.size / total) * 100
        return color(item, i) + ' ' + start + '% ' + n + '%'
      })
      box.innerHTML =
        '<button class="mapRing" aria-label="Visible items. Use arrows to select a category" style="width:' +
        Math.max(0, Math.min(w, h) - 10) +
        'px;background:conic-gradient(' +
        segments.join(',') +
        ')"><span class="hole" style="background:var(--card);color:var(--ink);inset:20%">' +
        bytes(total) +
        '</span></button>'
      ringKeys(
        box.firstChild,
        circles.map((x) => x.item),
        box.querySelector('.hole').innerHTML
      )
      box.firstChild.onclick = (e) => {
        const r = e.currentTarget.getBoundingClientRect()
        const x = e.clientX - r.left - r.width / 2,
          y = e.clientY - r.top - r.height / 2
        if (Math.hypot(x, y) < r.width * 0.3) return
        let at = ((Math.atan2(x, -y) / (2 * Math.PI) + 1) % 1) * total
        const hit = circles.find(({ item }) => (at -= item.size) < 0)
        if (hit) explore(hit.item).catch(fail)
      }
      icons()
      sweep()
      return
    }
    if (['Bars', 'List'].includes(mapMode)) {
      const peak = list.reduce((n, x) => Math.max(n, x.size), 1)
      box.innerHTML = list
        .map(
          (x, i) =>
            '<button class="category" style="color:inherit" data-do="' +
            bind(() => explore(x)) +
            '"><span class="grow clip">' +
            esc(x.path || x.name) +
            (mapMode === 'Bars' ? bar((100 * x.size) / peak, color(x, i)) : '') +
            '</span>' +
            bytes(x.size) +
            '</button>'
        )
        .join('')
      icons()
      sweep()
      return
    }
    if (mapMode === 'Treemap') {
      const root = d3.hierarchy({ children: circles.map((x) => x.item) }).sum((x) => x.size || 0)
      d3.treemap().size([w, h]).padding(3)(root)
      box.innerHTML = root
        .leaves()
        .map(
          ({ x0, x1, y0, y1, data }, i) =>
            '<button class="tile" title="' +
            label(data) +
            '" data-do="' +
            bind(() => explore(data)) +
            '" style="left:' +
            x0 +
            'px;top:' +
            y0 +
            'px;width:' +
            (x1 - x0) +
            'px;height:' +
            (y1 - y0) +
            'px;background:' +
            color(data, i) +
            '">' +
            esc(data.name) +
            '<br>' +
            bytes(data.size) +
            '</button>'
        )
        .join('')
      sweep()
      return
    }
    d3.packSiblings(circles)
    const bounds = d3.packEnclose(circles),
      scale = Math.min(w - 28, h - 8) / (2 * bounds.r)
    box.innerHTML = circles
      .map(({ x, y, r, item }, i) => {
        const d = Math.max(2, 2 * r * scale - 4)
        return (
          '<button class="bubble" title="' +
          label(item) +
          '" data-do="' +
          bind(() => explore(item)) +
          '" style="--color:' +
          color(item, i) +
          ';width:' +
          d +
          'px;height:' +
          d +
          'px;left:' +
          (w / 2 + (x - bounds.x) * scale - d / 2) +
          'px;top:' +
          (h / 2 + (y - bounds.y) * scale - d / 2) +
          'px;font-size:' +
          Math.min(18, Math.max(9, d / 11)) +
          'px">' +
          (d > 31 ? icon(glyphs[item.name] || (item.folder ? 'folder' : 'file')) : '') +
          (d > 98 ? '<span class="clip">' + esc(item.name) + '</span>' : '') +
          (d > 64 ? '<b>' + bytes(item.size) + '</b>' : '') +
          '</button>'
        )
      })
      .join('')
    icons()
    sweep()
  }
  const describe = (e) => {
    const title = e.target.closest('button[title]')?.title
    if (title) $('#mapCaption').textContent = title
  }
  for (const el of [box, $('#categories')]) el.onmouseover = el.onfocusin = describe
  filter.oninput = draw
  bubbleObserver = new ResizeObserver(draw)
  bubbleObserver.observe(box)
}
