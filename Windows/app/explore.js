let settingsTab = 'Appearance',
  settingsReturn,
  editMode,
  speechTimer
function announce(message) {
  const out = modal.open ? $('#dialogSpeech') : $('#spoken')
  if (!out) return
  out.textContent = ''
  clearTimeout(speechTimer)
  speechTimer = setTimeout(() => {
    out.textContent = message
  }, 80)
}
function statusSummary() {
  const lines = [page]
  if (activeScan) lines.push((activeScan.paused ? 'Paused. ' : 'Scanning. ') + scanSummary())
  else if (scanData) lines.push(scanData.items.length + ' files. ' + bytes(scanData.total) + ' on disk')
  if (scanData?.savedAt) lines.push('Saved scan from ' + new Date(scanData.savedAt).toLocaleString())
  if (measurement?.savedAt) lines.push('Disk measured ' + new Date(measurement.savedAt).toLocaleString())
  if (comparison) lines.push(comparison.progress)
  if (mapLoading) lines.push('Measuring folder')
  if (measuring) lines.push('Measuring disk usage')
  if (appsLoading) lines.push('Checking applications')
  if (busy) lines.push($('footer .grow')?.textContent || 'Working')
  return [...lines, bytes(sys.free) + ' free'].join('. ')
}
function settingsOpen(section = 'Appearance') {
  settingsTab = section
  return navigate('Settings')
}
function doneSettings() {
  return navigate(settingsReturn?.page || 'Overview', settingsReturn?.loc)
}
async function findFiles() {
  await navigate('Files')
  $('#search')?.focus()
}
function runShortcut(name) {
  const action = {
    'Quick Actions': starterWheel,
    Desktop: () => navigate('Starter'),
    'Find files': findFiles,
    'File Shelf': shelfPanel,
    'Restore files': restoreFiles,
    'Explore Floppy': exploreFloppy,
    Clipboard: clipboardPanel,
    Capture: capturePanel,
    Integrations: () => settingsOpen('Desktop'),
    'Live status': () => healthPanel(undefined, true),
    'System Tools': () => navigate('PC care'),
    'Scan Folder': chooseScan,
    'Quick Scan': quickScan,
    'Free space history': freeHistory,
    'Tray settings': () => settingsOpen('System tray'),
    'Desktop Utilities': () => navigate('Starter'),
    'All Activity': () => navigate('Activity'),
    Settings: () => settingsOpen(),
  }[name]
  if (action) return action()
  if (Object.hasOwn(scenes, name) && name !== 'Location') return navigate(name)
}
function exploreFloppy() {
  const go = (name) => () => runShortcut(name)
  const groups = {
    Workspaces: Object.keys(scenes)
      .filter((x) => !['Location', 'Settings', 'PC care', 'Starter', 'Studio'].includes(x))
      .map((n) => [
        n,
        {
          'Free Up Space': 'Review large files and cleanup suggestions',
          Files: 'Browse and organize your files',
          'Recently Deleted': 'Put files back from the Recycle Bin',
          Activity: 'Review transfers, copies and undo moves',
          'Cloud Drive': 'Connect Google Drive, Dropbox, OneDrive, Box and other providers',
          'Space Map': 'Explore disk usage by folder',
          Applications: 'Review installed apps and startup',
        }[n] || 'Open ' + n,
        go(n),
      ]),
    'Storage & cleanup': [
      [
        'Find duplicates',
        'Compare matching file contents',
        async () => {
          await navigate('Free Up Space')
          if (scanData && !activeScan) duplicates()
        },
      ],
      ['Try sample files', 'Practice with disposable files', sampleFiles],
      ['Scan options', 'Saved scans, exclusions and startup folders', () => settingsOpen('Files')],
      ['Scan This PC', 'Review visible folders in your user profile', () => scanPC()],
      ['Quick Scan', 'Measure your local personal folders', quickScan],
      ['Make room', 'Set a free space goal or a low space alert', () => showPlan()],
      ['Free space history', 'Read disk measurements over time', freeHistory],
      ['Graphs', '3D or flat rings, bars, bubbles and treemaps', () => settingsOpen('Storage')],
      ['App caches', 'Review browser and app storage', go('PC care')],
      ['Developer', 'Review dependencies, Docker, caches and projects', go('PC care')],
      ['System data', 'Review Windows storage recommendations', () => call('storage')],
      ['Schedule cleanup', 'Preview recurring cache checks', go('PC care')],
      ['Widget & alerts', 'Monitor free space and low storage', () => settingsOpen('Storage')],
      ['Cloud space', 'Compare space for cloud transfers', () => showPlan()],
      ['PC care', 'System tools and maintenance', go('PC care')],
    ],
    'Files & drives': [
      ['Action Ring', 'Launch shortcuts from any app', () => call('ring')],
      ['Quick Actions', 'Choose files for common tasks', starterWheel],
      ['Studio', 'Media, images, PDF tools and invoices', go('Studio')],
      ['Find files', 'Search your last scan', findFiles],
      ['File Shelf', 'Reopen saved files', shelfPanel],
      ['Scan Folder', 'Choose a local folder', chooseScan],
      ['Connect a Drive', 'Add storage or a vault', connect],
      ['Restore files', 'Recover a verified copy', restoreFiles],
      ['Add Account', 'Sign in with Google or another provider', () => addAccount()],
    ],
    'PC & desktop': [
      ['Appearance and colors', 'Theme · ' + Object.keys(themes).join(', '), () => settingsOpen()],
      ['Live status', 'Battery, processor, graphics, memory and network', go('Live status')],
      ['System tray', 'Shortcuts, gauges and refresh rate', go('Tray settings')],
      ['Desktop Utilities', 'Starter, focus, capture and clipboard', go('Desktop')],
      ['Clipboard', 'Review personal clipboard history', clipboardPanel],
      ['Capture', 'Take a screenshot', capturePanel],
      ['Integrations', 'File Explorer, login and keyboard shortcuts', go('Integrations')],
      ['Permissions', 'Folder access and Windows privacy', permissionsGuide],
      ['Settings', 'Preferences and diagnostics', go('Settings')],
      ['Floppy Help', 'Keyboard shortcuts', help],
    ],
  }
  panel(
    'Explore Floppy',
    '<input type="search" id="guideQuery" aria-label="Find a feature" placeholder="Search for a task, tool or setting"><small role="status" id="guideCount"></small><div id="guideResults"></div>',
    '',
    650
  )
  const input = $('#guideQuery'),
    box = $('#guideResults')
  let timer
  input.oninput = () => {
    const words = input.value.trim().toLowerCase().split(/\s+/)
    let count = 0,
      first
    const query = input.value.trim().toLowerCase()
    const rank = ([name]) =>
      name.toLowerCase() === query ? 0 : words.every((w) => name.toLowerCase().includes(w)) ? 1 : 2
    const sections = query
      ? [
          [
            'Results',
            Object.values(groups)
              .flat()
              .sort((a, b) => rank(a) - rank(b)),
          ],
        ]
      : Object.entries(groups)
    box.innerHTML = sections
      .map(([group, items]) => {
        const matches = items.filter(([name, detail]) =>
          words.every((w) => (name + ' ' + detail).toLowerCase().includes(w))
        )
        if (!matches.length) return ''
        count += matches.length
        first ??= matches[0][0]
        return (
          '<h3>' +
          esc(group) +
          '</h3>' +
          matches
            .map(
              ([name, description, fn]) =>
                '<button class="flat" data-do="' +
                bind(() => {
                  closeDialog()
                  return fn()
                }) +
                '">' +
                icon(scenes[name] || 'arrow-up-right') +
                '<span><b>' +
                esc(name) +
                '</b><small>' +
                esc(description) +
                '</small></span></button>'
            )
            .join('')
        )
      })
      .join('')
    icons()
    sweep()
    clearTimeout(timer)
    timer = setTimeout(() => {
      if (input.isConnected)
        $('#guideCount').textContent = count
          ? count + ' results. First, ' + first + '.'
          : 'No matches. Try another task.'
    }, 220)
  }
  input.onkeydown = (e) => {
    if (e.key === 'Enter' || e.key === 'ArrowDown') {
      e.preventDefault()
      box.querySelector('button')?.[e.key === 'Enter' ? 'click' : 'focus']()
    }
  }
  input.oninput()
  input.focus()
}
function permissionsGuide() {
  panel(
    'Permissions',
    '<p>Floppy scans folders your Windows account can read. It skips other profiles, vaults, protected files and known sync locations. Choose a single local folder to limit what you scan.</p><p>Screen capture and clipboard tools are optional. Cloud connections use Windows-protected credentials.</p>',
    btn('Windows privacy', () => call('privacySettings'), 'external-link') +
      primary('Choose Folder…', chooseScan, 'folder')
  )
}
function tabKeys(event) {
  const target = event.target.closest('.tabs, .settingsNav, .themeGrid')
  if (!target || !event.target.matches('button')) return
  const keys = ['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown']
  if (!keys.includes(event.key)) return
  const list = [...target.querySelectorAll('button:not(:disabled)')],
    index = list.indexOf(event.target)
  const grid = target.matches('.themeGrid')
  const step =
    grid && keys.indexOf(event.key) > 1 ? getComputedStyle(target).gridTemplateColumns.split(' ').length : 1
  event.preventDefault()
  const button = list[(index + (keys.indexOf(event.key) % 2 ? step : -step) + list.length) % list.length]
  button.focus()
  if (!grid) {
    const label = button.getAttribute('aria-label')
    button.click()
    setTimeout(
      () =>
        [...document.querySelectorAll('.tabs button,.settingsNav button')]
          .find((x) => x.getAttribute('aria-label') === label)
          ?.focus(),
      0
    )
  }
}
document.addEventListener('keydown', tabKeys)
const themeDescriptions = [
  'Emerald green with black in Dark Mode',
  'Sapphire and turquoise',
  'Teal and mint',
  'Violet and orchid',
  'Lavender, peach and mint',
  'Blush pink, raspberry and rosewood',
  'Silver, graphite and cobalt',
  'Warm ivory, burnt orange and vintage teal',
]
function appearanceControls(s) {
  editMode ??= modeFor(s)
  const mode = editMode,
    picked = themeFor(s, mode)
  const redraw = (selector) => {
    render()
    $(selector)?.focus({ preventScroll: true })
  }
  const preview = (name, i) => {
    const swatch = themes[name][Number(mode === 'dark')].split(' ')
    return (
      '<button aria-pressed="' +
      (name === picked) +
      '" aria-label="' +
      name +
      ', ' +
      themeDescriptions[i] +
      '" data-do="' +
      bind(async () => {
        await setting(mode + 'Theme', name)
        redraw('.themeGrid [aria-pressed=true]')
        announce(name + ' saved for ' + mode + ' mode')
      }) +
      '"><span aria-hidden="true" class="themeSample" style="background:#' +
      swatch[6] +
      '">' +
      swatch
        .slice(12, 17)
        .map((c) => '<i style="background:#' + c + '"></i>')
        .join('') +
      '</span>' +
      name +
      '</button>'
    )
  }
  return (
    line(
      'Appearance',
      select(
        ['System', 'Light Mode', 'Dark Mode'],
        { light: 'Light Mode', dark: 'Dark Mode' }[s.theme] || 'System',
        async (v) => {
          editMode = undefined
          await setting('theme', v.split(' ')[0].toLowerCase())
          redraw('#appearanceMode')
        },
        'appearanceMode'
      )
    ) +
    '<small id="modeSummary">' +
    modeFor(s) +
    ' mode · Light uses ' +
    themeFor(s, 'light') +
    ' · Dark uses ' +
    themeFor(s, 'dark') +
    '</small>' +
    line(
      'Edit theme',
      tabs(['Light', 'Dark'], Number(mode === 'dark'), (i) => {
        editMode = i ? 'dark' : 'light'
        redraw('.tabs .chosen')
      })
        .replace('aria-label="Light"', 'aria-label="Edit light theme"')
        .replace('aria-label="Dark"', 'aria-label="Edit dark theme"')
    ) +
    '<div class="themeGrid" role="group" aria-label="Edit ' +
    mode +
    ' theme">' +
    Object.keys(themes).map(preview).join('') +
    '</div>'
  )
}
darkMode.addEventListener('change', () => {
  const label = $('#modeSummary')
  if (label)
    label.textContent =
      modeFor(state.settings) +
      ' mode · Light uses ' +
      themeFor(state.settings, 'light') +
      ' · Dark uses ' +
      themeFor(state.settings, 'dark')
})
const launchEnabled = (s) => s.scan ?? !!s.last
function launchControls(s) {
  return (
    toggle('Measure disk usage at launch', s.measure, (v) => setting('measure', v)) +
    toggle('Scan files at launch', launchEnabled(s), (v) => setting('scan', v)) +
    line(
      'Folders',
      select(
        ['Last folder', 'My files', 'This PC'],
        s.launchScope || 'Last folder',
        (v) => setting('launchScope', v),
        'launchScope'
      )
    ) +
    '<small>My files checks local personal folders. This PC includes custom folders in your profile and skips app data and dependencies.</small>' +
    toggle('Check for exact duplicates after scans', s.compareLocal, (v) => setting('compareLocal', v)) +
    '<small>Reads local files with matching sizes to compare their contents.</small>'
  )
}
function trayControls(s, t) {
  const choices = ['Shortcuts', 'Activity', 'This PC']
  return (
    t('Show Floppy in the system tray and keep running when closed', 'tray', true) +
    line(
      'Open on',
      select(choices, s.trayTab || choices[0], (v) => setting('trayTab', v), 'trayTab')
    ) +
    line(
      'Update readings',
      select(
        ['2 seconds', '5 seconds', '10 seconds', '30 seconds'],
        (s.trayRate || 5) + ' seconds',
        (v) => setting('trayRate', parseInt(v)),
        'refreshRate'
      )
    ) +
    line(
      'Live value in tooltip',
      select(
        ['Free space', 'CPU', 'RAM', 'Off'],
        s.trayValue || 'Free space',
        (v) => setting('trayValue', v),
        'tooltip'
      )
    ) +
    '<h3>Gauges</h3>' +
    ['CPU', 'GPU', 'RAM'].map((x) => t(x, 'gauge' + x, true)).join('') +
    '<h3>Shortcuts</h3>' +
    ['Quick Actions', 'Desktop Utilities', 'Scan Folder', 'Free Up Space', 'Cloud Drive', 'Explore Floppy']
      .map((x, i) => t(x, 'trayLink' + i, i < 4))
      .join('')
  )
}
