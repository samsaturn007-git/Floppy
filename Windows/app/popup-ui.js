const bridge = window.panelAPI,
  main = document.querySelector('main')
const say = (text) => {
  document.querySelector('[role=status]').textContent = text
}
const bytes = (n) =>
  Number.isFinite(n)
    ? Math.abs(n) >= 1e9
      ? (n / 1e9).toFixed(1) + ' GB'
      : Math.abs(n) >= 1e6
        ? (n / 1e6).toFixed(1) + ' MB'
        : Math.round(n / 1e3) + ' KB'
    : 'Unavailable'
const escapeHTML = (x) =>
  String(x ?? '').replace(/[<>&"]/g, (c) => ({ '<': '&lt;', '>': '&gt;', '&': '&amp;', '"': '&quot;' })[c])
const icon = (name) => '<i data-lucide="' + name + '"></i>'
const rings = [
  [
    'Quick Actions',
    'Find files',
    'File Shelf',
    'Free Up Space',
    'Cloud Drive',
    'Restore files',
    'Files',
    'Explore Floppy',
  ],
  [
    'Desktop',
    'Clipboard',
    'Capture',
    'Integrations',
    'Live status',
    'Space Map',
    'Applications',
    'System Tools',
  ],
]
const symbols = [
  ['zap', 'search', 'layers', 'sparkles', 'hard-drive', 'history', 'folder', 'list-checks'],
  ['monitor', 'clipboard', 'camera', 'workflow', 'activity', 'grip', 'layout-grid', 'settings'],
]
const shortcuts = [
  'Quick Actions',
  'Desktop Utilities',
  'Scan Folder',
  'Free Up Space',
  'Cloud Drive',
  'Explore Floppy',
]
let prefs,
  kind,
  bank = 0,
  index = 0,
  tab,
  paused = false,
  gauge = 'CPU',
  series = [],
  sample,
  info,
  loading = false,
  timer
function launch(name) {
  bridge.command('launch', name)
}
function ring() {
  main.innerHTML =
    '<div class="orbit" role="group" aria-label="' +
    (bank ? 'Desktop Utilities' : 'Quick Actions') +
    '">' +
    rings[bank]
      .map((name, i) => {
        const a = ((i - 2) * Math.PI) / 4
        return (
          '<button data-launch="' +
          name +
          '" aria-pressed="' +
          (i === index) +
          '" style="left:' +
          (50 + 38 * Math.cos(a)) +
          '%;top:' +
          (50 + 38 * Math.sin(a)) +
          '%"><span>' +
          (i + 1) +
          '</span>' +
          icon(symbols[bank][i]) +
          name +
          '</button>'
        )
      })
      .join('') +
    '<button class="core" id="bank"><i class="bird"></i><strong>' +
    (bank ? 'Desktop Utilities' : 'Quick Actions') +
    '</strong><small>Tab to switch<br>Drop files here</small></button></div>'
  lucide.createIcons()
  main.querySelector('[aria-pressed=true]').focus()
  document.getElementById('bank').onclick = switchBank
}
function switchBank() {
  bank = 1 - bank
  index = 0
  ring()
  say(bank ? 'Desktop Utilities' : 'Quick Actions')
}
const tabs = ['Shortcuts', 'Activity', 'This PC']
const button = (name, symbol) => '<button data-launch="' + name + '">' + icon(symbol) + name + '</button>'
const line = (name, value) =>
  '<div class="row line"><div class="grow">' +
  escapeHTML(name) +
  '</div><b>' +
  escapeHTML(value) +
  '</b></div>'
const percent = (n) => (Number.isFinite(n) ? Math.round(n) + '%' : 'Unavailable')
function drawTray() {
  const focus = document.activeElement.id
  const scroll = main.scrollTop
  let body = ''
  if (tab === 'Shortcuts') {
    const values = info?.disk
    if (values) {
      const used = Math.max(0, values.total - values.free)
      const parts = Object.entries(info.groups || {}).filter(([, v]) => v > 0)
      const sum = parts.reduce((n, [, v]) => n + v, 0)
      const pieces = sum && sum <= used ? [...parts, ['Unmeasured', used - sum]] : [['Developer', used]]
      body +=
        '<section class="card"><h2>' +
        bytes(values.free) +
        ' free</h2><div class="allocation" role="img" aria-label="' +
        bytes(used) +
        ' used">' +
        pieces
          .map(
            ([n, v]) =>
              '<i style="background:' +
              storageColor(n) +
              ';width:' +
              (v * 100) / (values.total || 1) +
              '%"></i>'
          )
          .join('') +
        '</div><small>' +
        bytes(used) +
        ' used of ' +
        bytes(values.total) +
        '</small></section>'
    }
    body +=
      '<div class="trayLinks">' +
      shortcuts
        .map((x, i) =>
          (prefs['trayLink' + i] ?? i < 4)
            ? button(x, ['zap', 'monitor', 'folder', 'sparkles', 'hard-drive', 'search'][i])
            : ''
        )
        .join('') +
      '</div><button id="system">System details</button>' +
      (info
        ? '<section class="card">' +
          line('Pending work', info.pending) +
          line('Agent requests', info.requests) +
          '</section>'
        : '')
  } else if (tab === 'Activity') {
    body +=
      '<section class="card"><h2>In progress</h2>' +
      (info?.scan
        ? line(
            info.scan.paused ? 'Paused' : 'Scanning',
            info.scan.files +
              ' files · ' +
              bytes(info.scan.bytes) +
              ' · ' +
              Math.min(99, Math.floor(info.scan.fraction * 100)) +
              '%'
          )
        : '') +
      line('Pending work', info?.pending ?? '…') +
      line('Agent requests', info?.requests ?? '…') +
      (info?.progress
        ? line(info.progress.label, percent((100 * info.progress.done) / info.progress.total))
        : '') +
      '</section><section class="card"><h2>Recent actions</h2>' +
      (info?.recent
        .map((x) =>
          line(
            x.type,
            bytes(x.size) +
              ' · ' +
              new Date(x.time).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
          )
        )
        .join('') || '<p>No completed actions yet.</p>') +
      '</section>' +
      button('All Activity', 'history') +
      button('Free space history', 'chart-line') +
      (info?.requests ? button('Agents', 'workflow') : '')
  } else {
    const gauges = ['CPU', 'GPU', 'RAM'].filter((x) => prefs['gauge' + x] !== false)
    if (!gauges.includes(gauge)) gauge = gauges[0]
    const points = series.filter((x) => Number.isFinite(x[gauge]))
    const now = series.at(-1)?.time || Date.now()
    const trend = points
      .map(
        (x) =>
          '<i style="right:' +
          (now - x.time) / 600 +
          '%;height:' +
          Math.max(2, Math.min(100, x[gauge])) +
          '%"></i>'
      )
      .join('')
    const peak = points.length ? percent(Math.max(...points.map((x) => x[gauge]))) : 'Unavailable'
    body =
      '<div class="row spaced"><h2>This PC</h2><button id="pause">' +
      (paused ? 'Resume' : 'Pause') +
      '</button></div>' +
      (gauges.length
        ? '<div class="tabs">' +
          gauges
            .map(
              (x) =>
                '<button data-gauge="' +
                x +
                '" id="g' +
                x +
                '" class="' +
                (x === gauge ? 'chosen' : '') +
                '" aria-pressed="' +
                (x === gauge) +
                '">' +
                x +
                ' ' +
                percent(series.at(-1)?.[x]) +
                '</button>'
            )
            .join('') +
          '</div><div class="miniTrend">' +
          trend +
          '</div><small>Last minute · ' +
          gauge +
          ' peak ' +
          peak +
          '</small>'
        : '') +
      (sample
        ? '<section class="card">' +
          line('Processor', sample.processor) +
          line('Graphics', sample.gpu || 'Unavailable') +
          line('Memory free', bytes(sample.available) + ' of ' + bytes(sample.total)) +
          line('Disk activity', Number.isFinite(sample.disk) ? bytes(sample.disk) + '/s' : 'Unavailable') +
          line('Network', Number.isFinite(sample.network) ? bytes(sample.network) + '/s' : 'Unavailable') +
          line('Power', sample.power || 'Unavailable') +
          line('Battery', percent(sample.battery)) +
          (sample.cycles != null ? line('Battery cycles', sample.cycles) : '') +
          (sample.batteryHealth != null ? line('Estimated health', percent(sample.batteryHealth)) : '') +
          '</section>'
        : '<p>Checking available readings…</p>') +
      '<button id="read">Read system summary</button>'
  }
  main.innerHTML =
    '<div class="row spaced"><h2><span class="bird"></span> Floppy</h2><button id="close" class="flat" aria-label="Close">' +
    icon('x') +
    '</button></div><div class="tabs">' +
    tabs
      .map(
        (x, i) =>
          '<button id="t' +
          i +
          '" data-tab="' +
          x +
          '" aria-pressed="' +
          (tab === x) +
          '" class="' +
          (tab === x ? 'chosen' : '') +
          '">' +
          x +
          '</button>'
      )
      .join('') +
    '</div><div class="tabContent">' +
    body +
    '</div>' +
    '<div class="trayBottom">' +
    button('Overview', 'house') +
    button('Tray settings', 'settings') +
    '</div>'
  lucide.createIcons()
  for (const b of main.querySelectorAll('[data-launch]')) b.id = 'open-' + b.dataset.launch
  if (focus) document.getElementById(focus)?.focus({ preventScroll: true })
  main.scrollTop = scroll
}
async function tick() {
  if (loading || paused) return
  loading = true
  try {
    info = await bridge.command('summary')
    if (tab === 'This PC') {
      const result = await bridge.command('health')
      if (!paused && result) {
        sample = result
        const time = Date.now()
        series = series.filter((x) => time - x.time <= 60000)
        series.push({
          time,
          CPU: sample.cpu,
          GPU: sample.gpuLoad,
          RAM: 100 * (1 - sample.available / sample.total),
        })
      }
    }
    if (!paused) drawTray()
  } catch {
    say('Readings unavailable.')
  } finally {
    loading = false
  }
}
function chooseTab(name) {
  tab = name
  paused = false
  drawTray()
  main.scrollTop = 0
  document.querySelector('.tabs .chosen').focus()
  tick()
}
main.onclick = (e) => {
  const b = e.target.closest('button')
  if (!b) return
  if (b.dataset.launch) launch(b.dataset.launch)
  if (b.dataset.tab) chooseTab(b.dataset.tab)
  if (b.id === 'close') bridge.command('close')
  if (b.id === 'system') chooseTab('This PC')
  if (b.id === 'pause') {
    paused = !paused
    drawTray()
    if (!paused) tick()
  }
  if (b.id === 'read') say(document.querySelector('.tabContent').innerText)
  if (b.dataset.gauge) {
    gauge = b.dataset.gauge
    drawTray()
    say(b.innerText + '. ' + document.querySelector('.miniTrend+small').textContent)
  }
}
document.onkeydown = (e) => {
  if (e.key === 'Escape') return bridge.command('close')
  const arrow = ['ArrowLeft', 'ArrowUp', 'ArrowRight', 'ArrowDown'].indexOf(e.key)
  const step = arrow < 2 ? -1 : 1
  if (kind === 'ring') {
    if (e.key === 'Tab') {
      e.preventDefault()
      switchBank()
    }
    if (arrow >= 0) {
      e.preventDefault()
      index = (index + step + 8) % 8
      ring()
    }
    if (/^[1-8]$/.test(e.key)) {
      e.preventDefault()
      launch(rings[bank][+e.key - 1])
    }
  } else if (arrow >= 0 && e.target.closest('.tabs')) {
    e.preventDefault()
    const buttons = [...e.target.parentElement.children]
    const next = buttons[(buttons.indexOf(e.target) + step + buttons.length) % buttons.length]
    next.focus()
    next.click()
  }
}
document.ondragover = (e) => e.preventDefault()
document.ondrop = (e) => {
  e.preventDefault()
  if (kind === 'ring') bridge.drop([...e.dataTransfer.files])
}
bridge.onPreferences((data) => {
  prefs = data.preferences
  appearance(prefs)
  if (!kind) {
    kind = data.kind
    document.body.className = kind
    if (kind === 'ring') return ring()
    chooseTab(prefs.trayTab || tabs[0])
  }
  if (kind === 'tray') {
    clearInterval(timer)
    timer = setInterval(tick, Math.max(2, prefs.trayRate || 5) * 1000)
    drawTray()
  }
})
