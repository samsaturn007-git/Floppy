let appTime,
  restoring = false,
  snapshotEpoch = 0,
  leaving,
  comparison,
  diskRequest = 0,
  folderRequest = 0
function scanSummary() {
  const r = activeScan?.reading
  if (!r) return 'Checking folders…'
  return [
    r.fraction >= 1 ? 'Finishing' : 'About ' + Math.min(99, Math.floor(r.fraction * 100)) + '%',
    r.files.toLocaleString() + ' files',
    bytes(r.bytes),
    r.skipped ? r.skipped + ' skipped' : '',
  ]
    .filter(Boolean)
    .join(' · ')
}
function reportScan(reading) {
  const s = activeScan
  if (!s || s.request !== reading.request || s.paused) return
  s.reading = {
    files: s.files + reading.files,
    bytes: s.bytes + reading.bytes,
    skipped: s.skipped + reading.skipped,
    fraction: (s.index + reading.fraction) / s.count,
  }
  if ($('#backgroundReading')) $('#backgroundReading').textContent = scanSummary()
  const element = $('.scanReading')
  if (element) {
    element.querySelector('progress').value = s.reading.fraction
    element.querySelector('span').textContent = scanSummary()
  }
}
async function saveInventory(id, data, epoch = snapshotEpoch) {
  if (epoch !== snapshotEpoch || state.settings.snapshots === false) return
  try {
    return await call('saveScan', { id, data })
  } catch {
    toast('Could not save this scan. Check available storage and folder access.', true)
  }
}
async function reopenScans() {
  if (restoring) return
  restoring = true
  const s = state.settings,
    request = scanRequest,
    disk = diskRequest,
    epoch = snapshotEpoch
  const requested = launchEnabled(s) ? s.launchScope || 'Last folder' : null
  try {
    const profile = requested && requested !== 'My files' ? [] : await call('profile')
    const personal = profile.filter((x) => x.local).map((x) => x.path)
    const saved =
      s.snapshots === false
        ? {}
        : await call('restoreScans', { requested, last: s.last, personal, volume: sys.volume }).catch(() => {
            toast('Could not open saved scans. Check folder access.', true)
            return {}
          })
    if (snapshotEpoch !== epoch) return
    if (!appsLoading && !apps && saved.apps) {
      apps = saved.apps
      appTime = saved.appTime
    }
    if (!measuring && disk === diskRequest) {
      if (saved.disk) {
        measurement = saved.disk
        chartFromDisk()
      } else if (s.measure) measure().catch(fail)
    }
    if (!activeScan && request === scanRequest) {
      if (saved.files) {
        scanData = saved.files
        announce('Saved scan loaded. ' + scanData.items.length + ' files. Refresh to check for changes.')
        if (s.compareLocal && !scanData.matches) compareLocal(scanData)
      } else if (requested === 'This PC') scanPC(true).catch(fail)
      else if (requested === 'My files' && personal.length)
        scanProfileRoots(personal, profile.length - personal.length, true).catch(fail)
      else if (requested === 'Last folder')
        readFolders([s.last || sys.downloads], { background: true }).catch(fail)
    }
    render()
  } finally {
    restoring = false
  }
}
async function scanPC(background = false) {
  if (!background) await navigate('Free Up Space')
  await readFolders([sys.home], { personal: true, background })
}
function refreshScans() {
  if (apps) {
    apps = null
    appTime = null
    loadApps()
  }
  measure().catch(fail)
  if (scanData) return scanFolder(scanData.root, false, true)
  if (state.settings.launchScope === 'This PC') return scanPC(true)
  if (state.settings.launchScope === 'Last folder' && state.settings.last)
    return readFolders([state.settings.last], { background: true })
  return quickScan()
}
function backgroundStatus() {
  const banner = $('#backgroundWork')
  banner.hidden = true
  banner.innerHTML = ''
  if (activeScan && !$('#scanning') && activeScan.background) {
    const loc = activeScan.location
    banner.innerHTML =
      '<div class="grow"><b>' +
      (activeScan.paused ? 'Scan paused' : 'Scanning') +
      '</b> · <span id="backgroundReading">' +
      scanSummary() +
      '</span></div>' +
      btn('Show scan', () => (loc ? navigate('Location', loc) : navigate('Free Up Space'))) +
      btn('Cancel', () => controlScan('cancel'))
  } else if (comparison) {
    banner.innerHTML =
      '<span class="grow" id="comparisonText">' +
      esc(comparison.progress) +
      '</span>' +
      btn('Stop comparison', stopComparison)
  }
  banner.hidden = !banner.innerHTML
  sweep()
}
async function stopComparison() {
  comparison = null
  backgroundStatus()
  await call('abortComparison')
  if (filePages.includes(page) && !modal.open) render()
}
async function compareLocal(data, files = data.items, manual = false, full = true) {
  if (comparison || busy) return
  const current = { progress: 'Finding files of matching sizes…' }
  comparison = current
  backgroundStatus()
  const minimum = (parseInt(state.settings.duplicateSize) || 0) * 1e6
  try {
    const groups = await call('duplicates', {
      files: files.filter((x) => x.size >= minimum),
      localOnly: !manual,
    })
    if (comparison !== current) return
    if (data === scanData && full) await saveGroups(data, groups)
    if (comparison !== current) return
    comparison = null
    backgroundStatus()
    if (filePages.includes(page) && !modal.open && !busy) render()
    if (manual && currentData() === data && !modal.open && !busy) reviewDuplicates(groups)
    else if (manual) toast('Comparison finished · ' + groups.length + ' duplicate groups')
  } catch (err) {
    if (comparison === current) fail(err)
  } finally {
    if (comparison === current) {
      comparison = null
      backgroundStatus()
    }
  }
}
async function saveGroups(data, groups) {
  data.matches = groups
  if (data.token) await call('saveMatches', { id: data.scope, token: data.token, groups })
}
async function leaveWork(closing = false, name, loc) {
  if (leaving) return leaving
  const scan = activeScan
  const files =
    scan && (closing || (!scan.background && !!$('#scanning'))) && !(scan.drive && loc?.path === scan.path)
  const disk = measuring && (closing || ['Overview', 'Space Map'].includes(page))
  const appsWork = appsLoading && (closing || page === 'Applications')
  const map = mapLoading && (closing || page === 'Space Map')
  const compare = (closing || filePages.includes(page) || page === 'Location') && comparison
  if (!files && !disk && !appsWork && !map && !compare) return
  const generation = diskRequest,
    folder = folderRequest
  const names = [
    files ? 'File scan' : '',
    disk ? 'Disk measurement' : '',
    map ? 'Folder measurement' : '',
    appsWork ? 'Application scan' : '',
    compare ? 'Duplicate comparison' : '',
  ].filter(Boolean)
  leaving = call('leaveScan', { names })
    .then(async (abort) => {
      if (files && activeScan === scan) {
        if (abort) await controlScan('cancel', true)
        else scan.background = true
      }
      if (abort) {
        if (disk && generation === diskRequest) {
          ++diskRequest
          measuring = false
          await call('abortMeter', { request: generation })
        }
        if (map && folder === folderRequest) {
          ++folderRequest
          mapLoading = false
          await call('abortMeter', { request: folder, drill: true })
        }
        if (appsWork && appsLoading) {
          ++appRequest
          appsLoading = false
          await call('abortApps')
        }
        if (compare && comparison === compare) await stopComparison()
      }
    })
    .finally(() => {
      leaving = null
    })
  return leaving
}
function suggestedSteps(items) {
  const groups = [
    ['Large files', items.filter((x) => x.size >= 100e6)],
    [
      'Older installers',
      items.filter((x) => x.kind === 'Installers' && Date.now() - x.modified >= 30 * 864e5),
    ],
    ['Screenshots', items.filter((x) => x.kind === 'Images' && /^screen[ _-]?shot/i.test(x.name))],
    ['Recordings', items.filter((x) => x.kind === 'Video' && /recording|capture/i.test(x.name))],
    [
      'Downloads',
      items.filter((x) =>
        x.path.toLowerCase().startsWith(sys.downloads.toLowerCase() + (sys.windows ? '\\' : '/'))
      ),
    ],
  ]
  const matches = scanData.matches
  const sizes = new Set()
  const possible = items.some((x) => {
    if (!x.size || x.linked) return false
    if (sizes.has(x.size)) return true
    sizes.add(x.size)
    return false
  })
  const ranked = groups
    .filter(([, files]) => files.length)
    .map(([label, files]) => ({ label, files, size: files.reduce((n, x) => n + x.allocated, 0) }))
    .sort((a, b) => b.size - a.size)
  return (
    '<div class="row bar"><b>Suggested next steps</b>' +
    ranked
      .slice(0, 2)
      .map(({ label, files, size }) =>
        btn(
          label + ' · ' + bytes(size),
          () => {
            selected.clear()
            subset = files
            query = ''
            filter = 'All'
            render()
          },
          '',
          'tint'
        )
      )
      .join('') +
    (comparison
      ? 'Comparing local files…'
      : matches?.length
        ? btn(matches.length + ' duplicate groups', () => reviewDuplicates(matches), 'files')
        : possible && !matches
          ? btn('Compare matching sizes', duplicates, 'files')
          : btn('Check app caches', () => navigate('PC care'), 'hard-drive')) +
    '</div>'
  )
}
function ringKeys(element, items, original) {
  const list = items.filter((x) => x.size > 0)
  if (!list.length) return
  const total = list.reduce((n, x) => n + x.size, 0),
    hole = element.querySelector('.hole')
  let index = -1
  function highlight(i) {
    index = i
    const item = list[i]
    const text = item
      ? item.name + ' · ' + bytes(item.size) + ' · ' + ((100 * item.size) / total).toFixed(1) + '%'
      : 'Use the arrows to select a category'
    hole.innerHTML = item
      ? '<b>' +
        bytes(item.size) +
        '</b><small>' +
        esc(item.name) +
        '</small><small>' +
        ((100 * item.size) / total).toFixed(1) +
        '%</small>'
      : original
    element.setAttribute('aria-label', text)
  }
  element.onkeydown = (e) => {
    if (['ArrowLeft', 'ArrowUp', 'ArrowRight', 'ArrowDown'].includes(e.key)) {
      e.preventDefault()
      const step = ['ArrowLeft', 'ArrowUp'].includes(e.key) ? -1 : 1
      highlight(index < 0 ? (step > 0 ? 0 : list.length - 1) : (index + step + list.length) % list.length)
      announce(element.getAttribute('aria-label'))
    } else if (['Enter', ' '].includes(e.key) && index >= 0) {
      e.preventDefault()
      explore(list[index]).catch(fail)
    }
  }
  if (element.matches('.donut')) {
    element.onmousemove = (e) => {
      const r = element.getBoundingClientRect(),
        x = e.clientX - r.left - r.width / 2,
        y = e.clientY - r.top - r.height / 2
      let n = ((Math.atan2(x, -y) / Math.PI / 2 + 1) % 1) * total
      highlight(Math.hypot(x, y) < r.width * 0.35 ? -1 : list.findIndex((item) => (n -= item.size) < 0))
    }
    element.onmouseleave = () => {
      if (document.activeElement !== element) highlight(-1)
    }
    element.addEventListener('click', (e) => {
      if (index >= 0) {
        e.stopPropagation()
        explore(list[index]).catch(fail)
      }
    })
  }
}
async function freeHistory(period = '24 hrs') {
  const periods = ['1 hr', '24 hrs', '7 days', '30 days']
  const { start, end, rows } = await call('freeHistory', { period })
  const daily = period === '30 days'
  const high = Math.max(...rows.map((x) => (daily ? x.high : x.free))),
    low = Math.min(...rows.map((x) => (daily ? x.low : x.free)))
  const change = rows.length > 1 ? rows.at(-1).free - rows[0].free : null
  const summary =
    state.settings.recordSpace === false
      ? 'Space history is off. Enable it in Settings under Storage.'
      : rows.length
        ? rows.length +
          ' readings · Low ' +
          bytes(low) +
          ' · High ' +
          bytes(high) +
          (change === null ? '' : ' · ' + (change > 0 ? '+' : '') + bytes(change) + ' change')
        : 'No readings in this period. Floppy measures free space while open.'
  let index = rows.length - 1
  const position = (n) => 5 + (90 * (n - low)) / (high - low || 1)
  const graph = rows
    .map((x) => {
      const bottom = position(daily ? x.low : x.free)
      const height = daily ? position(x.high) - bottom : 0
      return (
        '<i style="left:' +
        ((x.time - start) / Math.max(1, end - start)) * 100 +
        '%;bottom:' +
        bottom +
        '%;height:' +
        height +
        '%"><b style="bottom:' +
        (height ? (100 * (position(x.free) - bottom)) / height : 0) +
        '%"></b></i>'
      )
    })
    .join('')
  function move(step, read = false) {
    index = Math.max(0, Math.min(rows.length - 1, index + step))
    const r = rows[index]
    const text = r
      ? index +
        1 +
        ' of ' +
        rows.length +
        ' · ' +
        new Date(r.time).toLocaleString() +
        ' · ' +
        bytes(r.free) +
        ' free' +
        (daily ? ' · Low ' + bytes(r.low) + ' · High ' + bytes(r.high) : '')
      : ''
    $('#readingText').textContent = text
    modal.querySelectorAll('.historyPlot i').forEach((el, i) => el.classList.toggle('current', i === index))
    announce((read ? period + '. ' + summary + '. ' : '') + text)
  }
  panel(
    'Free space history',
    tabs(periods, periods.indexOf(period), (i) => freeHistory(periods[i])) +
      '<b>' +
      esc(sys.name) +
      '</b><p>' +
      esc(summary) +
      '</p>' +
      (rows.length
        ? '<div role="group" tabindex="0" aria-label="Free space over time. Use left and right arrows to inspect readings" class="historyPlot">' +
          graph +
          '</div><small>Gaps indicate missing readings. ' +
          (daily ? 'Bars show the daily range and dots show the last reading.' : '') +
          '</small>'
        : '') +
      '<div id="readingText"></div><div class="row wrap">' +
      btn('Previous reading', () => move(-1), 'arrow-left', '', !rows.length) +
      btn('Next reading', () => move(1), 'arrow-right', '', !rows.length) +
      btn('Read summary', () => move(0, true), 'volume-2') +
      '</div>',
    btn('Clear History', () =>
      confirmAction(
        'Clear free space history?',
        '<p>Saved scans and receipts stay in place.</p>',
        'Clear',
        async () => {
          await call('clearFreeHistory')
          await freeHistory(period)
        },
        true
      )
    ) + primary('Done', closeDialog),
    680
  )
  if ($('.historyPlot'))
    $('.historyPlot').onkeydown = (e) => {
      if (['ArrowLeft', 'ArrowRight'].includes(e.key)) {
        e.preventDefault()
        move(e.key === 'ArrowRight' ? 1 : -1)
      }
    }
  move(0, true)
}
let historyPeriod = 'All time'
function activitySummary(records) {
  const completed = records.filter((x) => !x.pending)
  const copied = completed
    .filter((x) => ['Copy', 'Sync staging', 'Verified upload', 'Offline', 'Vault import'].includes(x.type))
    .reduce((n, x) => n + (x.size || 0), 0)
  const weeks = Array.from({ length: 4 }, (_, i) => {
    const now = Date.now(),
      start = now - (4 - i) * 7 * 864e5,
      end = start + 7 * 864e5
    const inWeek = (t) => t >= start && t <= end
    const rows = state.activity.filter((x) => !x.pending && inWeek(x.time))
    const recycled = rows.filter((x) => x.type === 'Recycle').length
    const restored =
      rows.filter((x) => x.type === 'Restore').length +
      state.activity.filter((x) => inWeek(x.restoredAt)).length
    const deleted = rows.filter((x) => x.type === 'Delete').length
    return line(
      date(start),
      recycled + ' recycled · ' + restored + ' restored · ' + deleted + ' permanently deleted'
    )
  })
  return (
    '<div class="row wrap spaced">' +
    tabs(['7 days', '30 days', 'All time'], ['7 days', '30 days', 'All time'].indexOf(historyPeriod), (i) => {
      historyPeriod = ['7 days', '30 days', 'All time'][i]
      render()
    }) +
    '<b>' +
    completed.length +
    ' completed · ' +
    bytes(copied) +
    ' copied</b></div>' +
    '<details class="card indent"><summary>Last Four Weeks</summary>' +
    weeks.join('') +
    '</details>'
  )
}
