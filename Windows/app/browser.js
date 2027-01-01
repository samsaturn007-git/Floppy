let recentDrive,
  gridView = false,
  activeScan,
  scanRequest = 0
let selected = new Set(),
  subset,
  filter = 'All',
  sort = 'On disk',
  group = 'None',
  query = '',
  visible = [],
  driveData,
  vaultItems,
  loading = false,
  anchor
function resetBrowser() {
  selected.clear()
  subset = null
  filter = 'All'
  sort = 'On disk'
  group = 'None'
  query = ''
  loading = false
  driveData = null
  vaultItems = null
  anchor = null
}
const filePages = ['Files', 'Organize', 'Free Up Space']
function scanNotice(text) {
  if (busy || $('footer:not([hidden]) .error')) return
  toast(text)
  $('footer').dataset.scanNotice = 'true'
}
function scanView() {
  const paused = activeScan.paused
  return (
    '<section id="scanning" class="scanner' +
    (paused ? ' paused' : '') +
    '">' +
    '<div class="sweep" aria-hidden="true"><div class="scanFolder"><i></i><i></i><span></span></div></div>' +
    '<h1 role="status">' +
    (paused ? 'Scan paused' : 'Scanning ' + esc(activeScan.label)) +
    '</h1>' +
    '<p>' +
    (paused ? 'Resume when you’re ready.' : 'Looking for files to review. Nothing will be moved.') +
    '</p>' +
    '<div class="scanReading"><progress aria-label="Estimated scan progress" max="1" value="' +
    (activeScan.reading?.fraction || 0) +
    '"></progress><span>' +
    scanSummary() +
    '</span></div>' +
    '<small>Estimated by top-level items. Large folders may take longer.</small>' +
    '<div class="row">' +
    btn(
      paused ? 'Resume' : 'Pause',
      () => controlScan(paused ? 'resume' : 'pause'),
      paused ? 'play' : 'pause',
      paused ? 'primary' : ''
    ) +
    btn('Cancel', () => controlScan('cancel')) +
    '</div></section>'
  )
}
async function controlScan(operation, silent = false) {
  if (!activeScan) return
  const { request } = activeScan
  const signal = call('scanControl', { request, operation })
  if (operation !== 'pause') activeScan.wake?.()
  if (operation === 'cancel') {
    ++scanRequest
    activeScan = null
    scanning = false
    if (!silent) {
      render()
      scanNotice('Scan cancelled')
    }
  } else {
    activeScan.paused = operation === 'pause'
    render()
    $('#scanning button')?.focus({ preventScroll: true })
  }
  await signal
}
async function readFolders(
  paths,
  { profile = false, personal = false, drive = false, skipped = 0, background = false } = {}
) {
  if (background && activeScan) return
  if (comparison) await stopComparison()
  if (activeScan) controlScan('cancel', true).catch(fail)
  if ($('footer[data-scan-notice]')) $('footer').hidden = true
  const request = ++scanRequest
  const path = paths[0]
  const label = personal ? 'This PC' : profile ? 'your folders' : base(path)
  const epoch = snapshotEpoch
  activeScan = {
    request,
    label,
    paused: false,
    drive,
    path,
    background,
    count: paths.length,
    index: 0,
    files: 0,
    bytes: 0,
    skipped,
    location: drive ? locationItem : null,
  }
  backgroundStatus()
  scanning = true
  const seen = new Set(),
    list = []
  if (drive ? locationItem?.path === path : filePages.includes(page) && (!background || !scanData)) render()
  const waitForResume = () =>
    new Promise((resume) => {
      activeScan.wake = resume
    })
  let completed = false
  try {
    let data
    for (const folder of paths) {
      if (request !== scanRequest) return
      try {
        data = await call('scan', { path: folder, drive, request, personal })
        if (request !== scanRequest) return
        activeScan.files += data.items.length
        activeScan.bytes += data.items.reduce((sum, x) => sum + x.size, 0)
        activeScan.skipped += data.skipped
        // A pause can cross a worker reply between two profile folders.
        if (activeScan?.request === request && activeScan.paused) await waitForResume()
        if (request !== scanRequest) return
        if (profile) {
          skipped += data.skipped
          for (const x of data.items) {
            if (seen.has(x.identity)) continue
            seen.add(x.identity)
            list.push(x)
          }
        }
      } catch (e) {
        if (!profile || /Stopped|Cancelled|Scan cancelled/i.test(e.message)) throw e
        skipped++
      }
      if (request === scanRequest) activeScan.index++
    }
    if (request !== scanRequest) return
    if (profile) {
      const folders = new Map()
      for (const x of list) {
        const path = dir(x.path).replace(/[\\/]$/, '')
        if (!folders.has(path)) folders.set(path, { path, name: base(path), size: 0, folder: true })
        folders.get(path).size += x.allocated
      }
      data = {
        folders: [...folders.values()].sort((a, b) => b.size - a.size),
        profile: true,
        roots: paths,
        root: sys.home,
        items: list,
        skipped,
        total: list.reduce((n, x) => n + x.allocated, 0),
      }
    }
    if (drive) {
      if (locationItem?.path !== path) {
        recentDrive = { path, data }
        return
      }
      driveData = data
    } else {
      if (state.keepers?.length) await refresh()
      if (!state.settings.id) await setting('measure', false)
      data.scope = personal ? 'This PC' : profile ? 'My files' : 'Last folder'
      if (!profile && !personal && launchEnabled(state.settings)) await setting('last', path)
      if (activeScan?.request === request && activeScan.paused) await waitForResume()
      if (request !== scanRequest) return
      scanData = data
      saveInventory(data.scope, data, epoch).then((token) => {
        data.token = token
        if (token && data.matches) saveGroups(data, data.matches).catch(fail)
      })
      if (state.settings.compareLocal) compareLocal(data)
    }
    if (drive || filePages.includes(page)) {
      selected = new Set(data.items.filter((x) => x.selected))
      subset = null
      query = ''
    }
    completed = true
    if (!background && (drive || filePages.includes(page)))
      scanNotice('Scan complete' + (data.skipped ? ' · ' + data.skipped + ' skipped' : ''))
  } catch (error) {
    if (request === scanRequest) throw error
  } finally {
    if (request === scanRequest) {
      activeScan = null
      scanning = false
      backgroundStatus()
      if (
        $('#scanning') ||
        (completed &&
          (filePages.includes(page) || page === 'Overview' || (drive && locationItem?.path === path)))
      )
        render()
    }
  }
}
async function scanFolder(path, drive = false, background = false) {
  if (!drive && scanData?.scope === 'This PC' && path === scanData.root) return scanPC(background)
  if (!drive && scanData?.profile && path === scanData.root)
    return scanProfileRoots(scanData.roots, 0, background)
  return readFolders([path], { drive, background })
}
async function quickScan() {
  const folders = await call('profile')
  const paths = folders.filter((x) => x.local).map((x) => x.path)
  if (!paths.length) throw Error('No local personal folders are available. Choose a folder to scan.')
  await navigate('Free Up Space')
  await scanProfileRoots(paths, folders.length - paths.length)
}
async function chooseScan() {
  const folder = await pick()
  if (!folder) return
  closeDialog()
  if (!['Free Up Space', 'Organize', 'Files'].includes(page)) await navigate('Free Up Space')
  resetBrowser()
  await readFolders([folder])
}
async function chooseCopy() {
  const paths = await pick('file', true)
  if (paths.length) reviewCopy(await call('files', { paths }))
}
function reviewCopy(files, root, destination) {
  if (!files.length) return
  const paths = files.map((x) => x.path)
  const copy = async (folder) => {
    if (!folder) return
    await perform(
      'copy',
      { paths, folder, base: root, identities: files.map((x) => x.identity) },
      'Verified ' + paths.length + ' files',
      () => navigate('Activity')
    )
  }
  panel(
    'Review Copy',
    '<h3>' +
      files.length +
      ' files · ' +
      bytes(files.reduce((s, x) => s + x.size, 0)) +
      '</h3><div class="scroll card indent" style="max-height:165px">' +
      files.map((x) => pathText(x.path)).join('') +
      '</div><p>Keep all originals. Floppy checks each copy with SHA-256. A sync folder only proves local staging.</p><h3>Choose a destination</h3>' +
      (destination
        ? line(
            pathText(destination),
            primary('Copy here', () => copy(destination), 'copy')
          )
        : '') +
      state.locations
        .map((x) =>
          line(
            esc(x.name) + ' · ' + esc(x.type),
            btn(
              'Copy & Verify',
              async () => {
                if (x.type === 'Vault' && !state.unlocked.includes(x.path)) {
                  const kit = await pick('file')
                  if (!kit) return
                  await call('unlock', { path: x.path, kit })
                }
                await copy(x.path)
              },
              'copy'
            )
          )
        )
        .join(''),
    btn('Connect a Drive…', connect, 'circle-plus') +
      primary('Copy & Verify to Folder…', async () => copy(await pick()), 'folder')
  )
}
function connect() {
  async function add(type) {
    let path = await pick(),
      kit
    if (!path) return
    if (type === 'New Vault') {
      path = await pick(
        'save',
        false,
        undefined,
        path.replace(/[\\/]$/, '') + (path.includes('\\') ? '\\' : '/') + 'Floppy Vault'
      )
      if (!path) return
      kit = await pick('save', false, 'Recovery.floppykit')
    } else if (type === 'Vault') kit = await pick('file')
    if (type.includes('Vault') && !kit) return
    await perform('connect', { path, type, kit }, 'Connected', (loc) => navigate('Location', loc))
  }
  panel(
    'Connect a Drive',
    ['Folder', 'Sync', 'New Vault', 'Vault']
      .map((type, i) =>
        line(
          '<h3>' +
            ['Folder or disk', 'Synced folder', 'Create a private vault', 'Open an existing vault'][i] +
            '</h3><small>' +
            [
              'Use a local folder or a mounted network share.',
              'Verify the local copy. Your sync client handles uploads.',
              'Save the recovery kit separately. Losing it means losing access.',
              'Choose the vault folder, then its recovery kit.',
            ][i] +
            '</small>',
          btn(i === 2 ? 'Create…' : 'Choose…', () => add(type), i > 1 ? 'lock' : 'folder')
        )
      )
      .join('') +
      line(
        '<h3>Cloud Drive</h3><small>Mount accounts together in File Explorer.</small>',
        btn('Add Account…', addAccount, 'cloud')
      ) +
      line(
        '<h3>Direct Cloud</h3><small>Browse, send and receive files.</small>',
        btn('Open…', direct, 'arrow-up-down')
      ),
    btn('Connect a server…', () => add('Folder'), 'server')
  )
}
async function restoreFiles() {
  panel(
    'Restore files',
    line(
      'Search verified receipts',
      primary('Activity', () => navigate('Activity'), 'list-checks')
    ) +
      line('Open an encrypted package', btn('Receive…', receiveShare, 'lock')) +
      state.locations
        .map((x) =>
          line(
            esc(x.name),
            btn('Open', () => navigate('Location', x), 'folder')
          )
        )
        .join(''),
    btn('Connect a Drive…', connect, 'circle-plus')
  )
}
function locationPage() {
  const x = locationItem
  const disconnect = btn(
    'Disconnect',
    () =>
      confirmAction(
        'Disconnect ' + x.name + '?',
        pathText(x.path) + '<p>Files stay on the drive.</p>',
        'Disconnect',
        () => perform('disconnect', x, 'Disconnected', () => navigate('Overview'))
      ),
    'unplug'
  )
  if (x.type !== 'Vault') {
    if (activeScan?.drive && activeScan.path === x.path) return scanView()
    return driveData
      ? fileBrowser()
      : '<div class="stack">' +
          hero(x.name) +
          feature(
            'hard-drive',
            'Scan this drive',
            x.path,
            primary('Scan again', () => scanFolder(x.path, true), 'scan') + disconnect
          ) +
          '</div>'
  }
  if (!state.unlocked.includes(x.path))
    return (
      '<div class="center"><div class="card">' +
      hero(x.name) +
      '<div class="indent"><p>Choose your recovery kit to unlock this vault.</p><div class="row">' +
      primary(
        'Unlock…',
        async () => {
          const kit = await pick('file')
          if (kit) await perform('unlock', { path: x.path, kit }, 'Vault unlocked')
        },
        'lock'
      ) +
      disconnect +
      '</div></div></div></div>'
    )
  if (!vaultItems && !loading) {
    loading = true
    call('vault', x)
      .then((items) => {
        if (locationItem === x) {
          vaultItems = items
          render()
        }
      })
      .finally(() => (loading = false))
  }
  const items = vaultItems || []
  async function action(ids, action) {
    const folder = action === 'export' ? await pick() : undefined
    if (action === 'export' && !folder) return
    vaultItems = null
    await perform(
      'vaultAction',
      { path: x.path, ids, action, folder },
      action === 'verify' ? 'Verified' : 'Done'
    )
  }
  return (
    '<div class="stack">' +
    hero(x.name, items.length + ' versions', true) +
    '<div class="row wrap">' +
    primary(
      'Import Files…',
      async () => {
        const paths = await pick('file', true)
        if (paths.length) {
          vaultItems = null
          await perform('copy', { paths, folder: x.path }, 'Encrypted and verified')
        }
      },
      'plus'
    ) +
    btn(
      'Export All…',
      () =>
        action(
          items.filter((i) => !i.deleted).map((i) => i.id),
          'export'
        ),
      'download'
    ) +
    btn('Layout Backups', () => layoutPanel(x.path), 'panels-top-left') +
    btn(
      'Lock',
      () => {
        vaultItems = null
        return perform('lock', x, 'Locked')
      },
      'lock'
    ) +
    disconnect +
    '</div><div class="card indent">' +
    (items
      .map((i) =>
        line(
          '<h3 class="path">' +
            esc(i.path) +
            '</h3><small>' +
            bytes(i.size) +
            ' · ' +
            date((i.created + 978307200) * 1000) +
            (i.deleted ? ' · Recently Deleted' : '') +
            '</small>',
          i.deleted
            ? btn('Put Back', () => action([i.id], 'restore')) +
                btn('Purge', () =>
                  confirmAction(
                    'Permanently remove this version?',
                    pathText(i.path),
                    'Purge',
                    () => action([i.id], 'purge'),
                    true
                  )
                )
            : btn('', () => vaultPreview(x.path, i), 'eye', '', false, 'Preview') +
                btn('Verify', () => action([i.id], 'verify')) +
                btn('Export…', () => action([i.id], 'export')) +
                btn(
                  '',
                  () =>
                    confirmAction('Move to Recently Deleted?', pathText(i.path), 'Move', () =>
                      action([i.id], 'delete')
                    ),
                  'trash-2',
                  '',
                  false,
                  'Recently Deleted'
                )
        )
      )
      .join('') || 'Import files to begin.') +
    '</div></div>'
  )
}
function empty(title, copy, buttons) {
  return (
    '<div class="center"><section class="startPanel">' +
    badge(scenes[page]) +
    '<h1>' +
    esc(title) +
    '</h1><p>' +
    esc(copy) +
    '</p><div class="row wrap">' +
    buttons +
    '</div></section></div>'
  )
}
const currentData = () => (locationItem ? driveData : scanData)
function fileBrowser() {
  const data = currentData(),
    organize = page === 'Organize'
  if (activeScan && !activeScan.drive && (!activeScan.background || !data)) return scanView()
  if (!data)
    return empty(
      organize ? 'Organize your files' : page === 'Files' ? 'Browse your files' : 'Find large files',
      'Quick Scan checks your local personal folders. You can also choose a single folder. Originals stay in place.',
      primary('Quick Scan', quickScan, 'scan', scanning) +
        btn('Choose Folder…', chooseScan, 'folder') +
        btn('Scan profile…', profileScan) +
        btn('Scan This PC', () => scanPC(), 'monitor') +
        btn('Try samples', sampleFiles) +
        btn('Search saved text…', () => savedSearch(), 'search')
    )
  const items = subset || data.items,
    kinds = [...new Set(items.map((x) => x.kind))],
    size = items.reduce((s, x) => s + x.allocated, 0)
  const button = locationItem
    ? btn(
        'Disconnect',
        () => perform('disconnect', locationItem, 'Disconnected', () => navigate('Overview')),
        'unplug'
      )
    : btn('Choose Folder…', chooseScan, 'folder')
  const tools = organize
    ? toggle('Auto-rescan', state.settings.auto, (v) => setting('auto', v))
    : btn('Largest Folders', folders, 'folder-tree') + btn('Find Duplicates', duplicates, 'files')
  return (
    '<div class="browser">' +
    hero(
      locationItem?.name ||
        (data.scope === 'This PC' ? 'This PC' : data.profile ? 'Personal folders' : base(data.root)),
      '<b>' +
        bytes(size) +
        (items.some((x) => x.allocationKnown === false)
          ? ' estimated · includes logical sizes'
          : ' on disk') +
        '</b>' +
        (data.savedAt
          ? ' · Saved ' + esc(new Date(data.savedAt).toLocaleString()) + ' · Refresh for changes'
          : ''),
      true
    ) +
    '<div class="bar row">' +
    button +
    (locationItem
      ? ''
      : btn('Library', libraryTools, 'library') +
        (page === 'Files'
          ? btn('Shelf', shelfPanel, 'layers')
          : btn('Review plan', showPlan, 'list-checks'))) +
    '<div class="grow"></div>' +
    btn('', () => scanFolder(data.root, !!locationItem), 'rotate-cw', '', false, 'Refresh') +
    tools +
    '</div>' +
    (organize
      ? '<div class="row green" style="background:var(--soft);border-radius:8px;padding:6px 12px">' +
        icon('sparkles') +
        ' Organize loose files · ' +
        bytes(size) +
        '</div>'
      : '<div class="meter" style="height:7px">' +
        kinds
          .map(
            (k, i) =>
              '<i title="' +
              k +
              '" style="background:' +
              color({}, i) +
              ';width:' +
              (100 * items.reduce((n, x) => n + (x.kind === k ? x.allocated : 0), 0)) / (size || 1) +
              '%"></i>'
          )
          .join('') +
        '</div>') +
    (page === 'Free Up Space' && !subset ? suggestedSteps(items) : '') +
    (!organize && !locationItem && !subset ? cloudSuggestion(items) : '') +
    '<div class="row bar">' +
    select(['All', ...kinds], filter, (x) => {
      filter = x
      filterRows()
    }) +
    select(
      ['Sort', 'On disk', 'Name', 'Accessed', 'Modified', 'Kind'],
      sort === 'On disk' ? 'Sort' : sort,
      (x) => {
        sort = x === 'Sort' ? 'On disk' : x
        filterRows()
      }
    ) +
    select(['Group', 'Kind', 'Folder', 'Month', 'Source'], group, (x) => {
      group = x === 'Group' ? 'None' : x
      filterRows()
    }) +
    '<input class="grow" type="search" id="search" placeholder="Search · Ctrl F" value="' +
    esc(query) +
    '">' +
    (subset
      ? btn('Show All', () => {
          subset = null
          render()
        })
      : '') +
    (page === 'Files'
      ? btn(
          '',
          () => {
            gridView = !gridView
            render()
          },
          gridView ? 'list' : 'layout-grid',
          '',
          false,
          gridView ? 'List view' : 'Grid view'
        )
      : '') +
    btn('Select All', () => {
      selected = new Set(visible)
      filterRows()
    }) +
    '</div><div id="chips" class="row wrap"></div><div class="fileSplit"><div class="card scroll grow"><table><thead><tr>' +
    ['Name', 'Kind', 'Accessed', 'On disk', 'Review']
      .map(
        (s, i) =>
          '<th style="width:' +
          [29, 17, 19, 15, 20][i] +
          '%" data-do="' +
          bind(() => {
            if (i < 4) sort = s
            filterRows()
          }) +
          '">' +
          s +
          '</th>'
      )
      .join('') +
    '</tr></thead><tbody id="rows"></tbody></table></div>' +
    (page === 'Files' ? '<section class="card scroll inspector" id="inspector"></section>' : '') +
    '</div><div id="fileActions"></div></div>'
  )
}
function matchText(x, q) {
  return library.match(x, library.parse(q))
}
function filterRows() {
  const d = currentData(),
    items = subset || d.items
  $('#search').oninput = (e) => {
    query = e.target.value
    filterRows()
  }
  const parsed = library.parse(query)
  $('#chips').innerHTML = chips(parsed)
  const groupFor = (x) =>
    group === 'Source'
      ? x.origin || 'Unknown'
      : group === 'Kind'
        ? x.kind
        : group === 'Folder'
          ? dir(x.path)
          : group === 'Month'
            ? new Date(x.modified).toISOString().slice(0, 7)
            : ''
  visible = items
    .filter((x) => (filter === 'All' || filter === x.kind) && library.match(x, parsed))
    .sort(
      (a, b) =>
        groupFor(a).localeCompare(groupFor(b)) ||
        {
          Name: () => a.name.localeCompare(b.name),
          Kind: () => a.kind.localeCompare(b.kind),
          Accessed: () => b.access - a.access,
          Modified: () => b.modified - a.modified,
          'On disk': () => b.allocated - a.allocated,
        }[sort]()
    )
  const set = new Set(visible)
  selected = new Set([...selected].filter((x) => set.has(x)))
  let count = 0,
    prev = ''
  const rows = $('#rows')
  rows.closest('table').classList.toggle('fileGrid', gridView && page === 'Files')
  rows.innerHTML = ''
  function more() {
    const end = Math.min(visible.length, count + 400)
    let html = ''
    for (; count < end; count++) {
      const x = visible[count],
        g = groupFor(x)
      if (g !== prev) html += '<tr class="group"><td colspan="5">' + esc(g) + '</td></tr>'
      prev = g
      html +=
        '<tr tabindex="0" data-index="' +
        count +
        '" class="' +
        (selected.has(x) ? 'selected' : '') +
        '" title="' +
        esc(x.path) +
        '"><td>' +
        icon(
          { Images: 'image', Audio: 'music', Video: 'video', Archives: 'archive' }[x.kind] || 'file-text'
        ) +
        esc(x.name) +
        '</td><td>' +
        esc(group === 'Source' ? x.origin || 'Unknown' : x.kind) +
        '</td><td>' +
        date(x.access) +
        '</td><td>' +
        (x.allocationKnown === false ? '≈ ' : '') +
        bytes(x.allocated) +
        '</td><td class="muted">' +
        (x.linked
          ? 'Hard link · keep'
          : x.size >= 100000000
            ? 'Large file'
            : Date.now() - x.access > 90 * 864e5
              ? 'Unused 90+ days'
              : x.kind === 'Installers'
                ? 'Check installer'
                : 'Keep original') +
        '</td></tr>'
    }
    rows.insertAdjacentHTML('beforeend', html)
    icons()
  }
  more()
  const box = rows.closest('.scroll')
  box.onscroll = () => {
    if (count < visible.length && box.scrollTop + box.clientHeight + 300 >= box.scrollHeight) more()
  }
  rows.onclick = (e) => {
    const i = e.target.closest('[data-index]')?.dataset.index
    if (i == null) return
    const x = visible[i]
    if (e.shiftKey && anchor != null) {
      for (const v of visible.slice(Math.min(anchor, +i), Math.max(anchor, +i) + 1)) selected.add(v)
    } else if (e.ctrlKey || e.metaKey) {
      if (selected.has(x)) selected.delete(x)
      else selected.add(x)
    } else selected = new Set([x])
    anchor = +i
    for (const row of rows.querySelectorAll('[data-index]'))
      row.classList.toggle('selected', selected.has(visible[row.dataset.index]))
    selectionActions()
  }
  rows.onkeydown = (e) => {
    if (['ArrowUp', 'ArrowDown', 'Enter'].includes(e.key)) {
      e.preventDefault()
      if (e.key === 'Enter') {
        e.target.click()
        quickActions([...selected][0])
        return
      }
      const at = Number(e.target.dataset.index) + (e.key === 'ArrowUp' ? -1 : 1)
      if (at >= count && count < visible.length) more()
      const row = rows.querySelector('[data-index="' + at + '"]')
      row?.focus()
      row?.click()
    }
  }
  rows.ondblclick = () => preview([...selected][0])
  selectionActions()
}
function selectionActions() {
  const items = [...selected],
    d = currentData(),
    org = page === 'Organize'
  if ($('#inspector')) $('#inspector').innerHTML = inspector(items, d)
  if (!locationItem && !d.profile) {
    for (const x of d.items) x.selected = selected.has(x)
    call('remember', { path: d.root, ids: items.map((x) => x.identity) }).catch(fail)
  }
  $('#fileActions').innerHTML =
    '<div class="row wrap"><div class="grow"><b>' +
    (items.length
      ? items.length + ' selected'
      : visible.length === d.items.length
        ? 'All files'
        : visible.length + ' matching files') +
    (d.skipped ? ' · ' + d.skipped + ' skipped' : '') +
    '</b><br><small>Press Space to preview a file.</small></div>' +
    (items.length && items.length <= 20 && !locationItem
      ? btn('Quick Actions', () => selectionWheel(items), 'circle-dot')
      : '') +
    (items.length > 1 && studioSelection(items) ? btn('Studio', () => studio(items), 'wand-sparkles') : '') +
    btn('Inspect', () => preview(items[0]), 'info', '', items.length !== 1) +
    btn('More…', () => fileMenu(items), 'ellipsis', '', !items.length) +
    primary(
      org ? 'Preview Changes' : 'Review Copy',
      () => (org ? organizePanel(items) : reviewCopy(items, d.profile ? undefined : d.root)),
      org ? 'eye' : 'copy',
      !items.length
    ) +
    '</div>'
  icons()
  sweep()
}
function fileMenu(items, external = false) {
  const paths = items.map((x) => x.path)
  panel(
    'Review ' + paths.length + ' files',
    (external
      ? '<div class="scroll" style="max-height:150px">' +
        paths.map(pathText).join('') +
        '</div><p>Organize requires one source folder. Studio checks format compatibility before export.</p>'
      : '') +
      btn(
        'Review Copy',
        () => reviewCopy(items, external || currentData()?.profile ? undefined : currentData()?.root),
        'copy'
      ) +
      btn('Add to shelf', () => addShelf(items), 'layers') +
      btn('Studio', () => studio(items), 'wand-sparkles') +
      btn('Favorite folders…', () => favoriteFolders(items), 'star') +
      btn('Terminal here', () => call('terminal', items[0]), 'terminal') +
      btn('Migration…', migration, 'folder-input') +
      btn(
        'Duplicate',
        () =>
          perform('copy', { paths, identities: items.map((x) => x.identity), folder: dir(items[0].path) }),
        'copy-plus'
      ) +
      btn(
        'Create ZIP…',
        async () => {
          const folder = await pick()
          if (folder) await perform('zipFiles', { items, folder })
        },
        'archive'
      ) +
      btn(
        'Organize…',
        () => organizePanel(items, undefined, undefined, external ? dir(items[0].path) : undefined),
        'folder-cog',
        '',
        external && items.some((x) => dir(x.path) !== dir(items[0].path))
      ) +
      btn('Keep Offline', () => perform('offline', { paths }, 'Offline copies verified'), 'pin') +
      btn('Move to Cloud Drive…', () => cloudMove(items), 'cloud-upload') +
      btn('Move to Recycle Bin…', () => trash(items), 'trash-2')
  )
}
async function trash(items) {
  closeDialog()
  await perform('trash', { items }, 'Sent to Recycle Bin', () => {})
  if (currentData()) await scanFolder(currentData().root, !!locationItem)
}
async function preview(x) {
  if (!x) return
  const data = await call('inspect', x)
  panel(
    x.name,
    pathText(x.path) +
      '<small>' +
      bytes(x.size) +
      ' · ' +
      date(x.modified) +
      '</small>' +
      (data.image
        ? '<img class="preview" src="' + data.image + '">'
        : data.text
          ? '<pre>' + esc(data.text) + '</pre>'
          : x.kind === 'Video' || x.kind === 'Audio'
            ? '<video controls src="' +
              esc(
                'file:///' +
                  x.path
                    .replaceAll('\\', '/')
                    .split('/')
                    .map((v, i) => (i ? encodeURIComponent(v) : v))
                    .join('/')
              ) +
              '"></video>'
            : '<p>Open the containing folder to view this file.</p>'),
    btn('Show in Explorer', () => call('reveal', x), 'folder') +
      primary('Review Copy', () => reviewCopy([x]), 'copy'),
    730
  )
}
function migration() {
  panel(
    'Plan a Migration',
    '<p>Scan a folder, then select the files you want to copy. System folders stay in place.</p>' +
      ['desktop', 'documents', 'downloads']
        .map((k) =>
          btn(
            base(sys[k]),
            async () => {
              closeDialog()
              await scanFolder(sys[k])
            },
            'folder'
          )
        )
        .join('')
  )
}
function folders() {
  panel(
    'Largest Folders',
    '<p>Direct file allocations by folder</p>' +
      currentData()
        .folders.map((x) =>
          line(
            pathText(x.path),
            btn(bytes(x.size), () => {
              subset = currentData().items.filter((i) => dir(i.path).replace(/[\\/]$/, '') === x.path)
              closeDialog()
              render()
            })
          )
        )
        .join('')
  )
}
function duplicates() {
  const data = currentData(),
    files = subset || data.items,
    full = !subset && !locationItem
  confirmAction(
    'Compare file contents?',
    '<p>Reading matching sizes can download synced files. Review each pair before removing anything.</p>',
    'Find Duplicates',
    () => compareLocal(data, files, true, full)
  )
}
function reviewDuplicates(groups) {
  const excluded = new Set()
  let strategy = 'Oldest',
    folder
  const draw = () =>
    panel(
      'Duplicate files',
      '<div class="row wrap">Keep ' +
        select(['Oldest', 'Newest', 'In folder'], strategy, async (v) => {
          if (v === 'In folder') {
            folder = await pick()
            if (!folder) return draw()
          }
          strategy = v
          draw()
        }) +
        (folder && strategy === 'In folder' ? pathText(folder) : '') +
        btn('Reset exclusions', () => {
          excluded.clear()
          draw()
        }) +
        '</div>' +
        (groups
          .map((g) => {
            const lock = state.keepers.find((k) => k.id === g[0].hash)
            const list = g
              .filter((x) => !excluded.has(x.identity))
              .sort((a, b) => (strategy === 'Newest' ? -1 : 1) * (a.modified - b.modified))
            const prefix = folder?.toLowerCase().replace(/[\\/]+$/, '') + '/'
            const inside = (x) => x.path.toLowerCase().replaceAll('\\', '/').startsWith(prefix)
            const keeper = lock
              ? list.find((x) => x.path === lock.path && x.identity === lock.identity)
              : strategy === 'In folder'
                ? list.find(inside)
                : list[0]
            return (
              '<div class="card indent"><b>' +
              list.length +
              ' copies · ' +
              bytes(g[0].size) +
              '</b>' +
              (lock
                ? line(
                    'Locked · ' + pathText(lock.path),
                    btn('Unlock', async () => {
                      await call('lockKeeper', { hash: lock.hash, unlock: true })
                      await refresh()
                      draw()
                    })
                  )
                : '') +
              (!keeper ? '<p>Keeper outside this review or changed. Removal blocked.</p>' : '') +
              list
                .map((x) =>
                  line(
                    pathText(x.path) + date(x.modified) + (x === keeper ? ' · Keep' : ''),
                    (lock && x !== keeper
                      ? btn('Make keeper…', () =>
                          confirmAction(
                            'Change the protected copy?',
                            pathText(lock.path) +
                              '<p>The old copy will lose its keeper lock. Floppy will verify and protect this copy instead.</p>' +
                              pathText(x.path),
                            'Verify and change',
                            async () => {
                              await call('lockKeeper', {
                                path: x.path,
                                identity: x.identity,
                                hash: lock.hash,
                                replace: {
                                  path: lock.path,
                                  identity: lock.identity,
                                  volume: lock.volume,
                                },
                              })
                              await refresh()
                              draw()
                            }
                          )
                        )
                      : '') +
                      (keeper && x !== keeper && !(strategy === 'In folder' && inside(x))
                        ? btn('Review Pair', () => pair(x, keeper))
                        : '') +
                      (lock?.identity === x.identity
                        ? ''
                        : btn(lock ? 'Reassign' : 'Lock', async () => {
                            await call('lockKeeper', x)
                            await refresh()
                            draw()
                          })) +
                      btn('Exclude', () => {
                        excluded.add(x.identity)
                        draw()
                      })
                  )
                )
                .join('') +
              '</div>'
            )
          })
          .join('') || 'No identical files found.'),
      '',
      800
    )
  draw()
}
function pair(a, b) {
  panel(
    'Review Pair',
    '<h3>Keep</h3>' +
      pathText(b.path) +
      '<h3>Send to Recycle Bin</h3>' +
      pathText(a.path) +
      '<small>Matching SHA-256</small>' +
      pathText(a.hash) +
      (state.keepers.some((k) => k.id === a.hash)
        ? btn('Unlock keeper', () => perform('lockKeeper', { hash: a.hash, unlock: true }))
        : btn('Lock keeper', () => perform('lockKeeper', b))),
    btn(
      'Swap',
      () => pair(b, a),
      '',
      '',
      state.keepers.some((k) => k.id === a.hash)
    ) +
      btn('Cancel', closeDialog) +
      btn(
        'Recycle duplicate',
        async () => {
          const matches = await call('duplicates', { files: [a, b] })
          if (!matches.length || matches[0][0].hash !== a.hash) throw Error('Match changed.')
          await perform('trash', { items: [a], keeper: b }, 'Recycled', () => {})
          await scanFolder(currentData().root, !!locationItem)
        },
        'trash-2',
        'danger'
      )
  )
}
function organizePanel(files, preset, job, explorerRoot) {
  const names = files.map((x) => x.name)
  const included = () => files.map((_, i) => i).filter((i) => $('#include' + i).checked)
  const update = () => {
    const n = included().length
    const submit = $('dialog .buttons .primary')
    submit.disabled = !n
    submit.textContent = n === 1 ? 'Move 1 file' : 'Move ' + n + ' files'
    $('#suggestions button').disabled = !n
  }
  async function suggest() {
    const indexes = included(),
      status = $('#namingStatus')
    const controls = [...modal.querySelectorAll('input, select, #suggestions button, .buttons .primary')]
    const stop = () => call('stopSuggestions')
    modal.addEventListener('close', stop, { once: true })
    for (const c of controls) c.disabled = true
    status.textContent = 'Reading selected files on this PC…'
    $('#stopNames').hidden = false
    try {
      const result = await call('suggest', { files: indexes.map((i) => files[i]) })
      if (!status.isConnected) return
      result.forEach(({ name, folder }, k) => {
        const i = indexes[k]
        $('#n' + i).value = name
        if (!preset) $('#f' + i).value = folder
      })
      status.textContent = 'Review each name and folder before moving.'
    } catch (e) {
      if (status.isConnected) status.textContent = e.message.split('Error: ').pop()
    } finally {
      modal.removeEventListener('close', stop)
      if (status.isConnected) {
        for (const c of controls) c.disabled = false
        $('#stopNames').hidden = true
        update()
      }
    }
  }
  const folder = (x, kind) =>
    preset ||
    {
      Kind: x.kind,
      Extension: x.ext || 'Other',
      Month: new Date(x.modified).toISOString().slice(0, 7),
      Custom: '',
    }[kind]
  panel(
    'Preview Changes',
    '<div class="row wrap">' +
      '<span id="suggestions">' +
      btn('Suggest Names', suggest, 'sparkles') +
      '</span>' +
      '<span id="stopNames" hidden>' +
      btn('Stop', () => call('stopSuggestions')) +
      '</span>' +
      btn('Number…', () => {
        const prefix = val('batchPrefix')
        included().forEach(
          (i, k) => ($('#n' + i).value = prefix + ' ' + String(k + 1).padStart(2, '0') + '.' + files[i].ext)
        )
      }) +
      '<input aria-label="Batch prefix" id="batchPrefix" value="File" style="width:90px">Use Rules ' +
      select(['Kind', 'Extension', 'Month', 'Custom'], 'Kind', (v) =>
        included().forEach((i) => ($('#f' + i).value = folder(files[i], v)))
      ) +
      '</div><small><span id="namingStatus">Suggestions use local text, PDF and English image recognition. Conflicts get a number.</span></small>' +
      files
        .map(
          (x, i) =>
            '<div><label class="row"><input type="checkbox" checked id="include' +
            i +
            '" data-change="' +
            bind(update) +
            '">' +
            pathText(x.path) +
            '</label><div class="row"><input class="grow" aria-label="Folder" id="f' +
            i +
            '" placeholder="Folder" value="' +
            esc(folder(x, 'Kind')) +
            '"><input class="grow" id="n' +
            i +
            '" value="' +
            esc(names[i]) +
            '"></div></div>'
        )
        .join(''),
    btn('Cancel', closeDialog) +
      primary(
        'Move ' + files.length + ' files',
        async () => {
          const changes = files
            .map((x, i) => ({
              path: x.path,
              identity: x.identity,
              folder: val('f' + i),
              name: val('n' + i),
            }))
            .filter((_, i) => $('#include' + i).checked)
          await perform(
            'organize',
            {
              changes,
              base: explorerRoot || job?.path || (currentData()?.profile ? undefined : currentData()?.root),
            },
            'Moved and recorded',
            () => {}
          )
          if (explorerRoot) return navigate('Activity')
          if (job) await call('editJob', { id: job.id, clear: true })
          if (currentData()) await scanFolder(currentData().root, !!locationItem)
          else await navigate('Activity')
        },
        'folder-input'
      ),
    760
  )
  update()
}
async function vaultPreview(path, item) {
  const value = await call('vaultPreview', { path, id: item.id })
  panel(
    item.path,
    value.image ? '<img class="preview" src="' + value.image + '">' : '<pre>' + esc(value.text) + '</pre>'
  )
}
async function layoutPanel(path, app = 'Code') {
  const versions = await call('layout', { path, app, method: 'list' })
  const plan = state.layouts.find((x) => x.path === path && x.app === app)
  async function run(method, id) {
    await call('layout', { path, app, method, id })
    await refresh()
    vaultItems = null
    render()
    await layoutPanel(path, app)
  }
  async function preview(id) {
    const changes = await call('layout', { path, app, method: 'preview', id })
    panel(
      'Preview layout',
      changes.map((x) => line(esc(x.key), esc(x.from) + ' → ' + esc(x.to))).join('') ||
        'No matching changes.',
      btn('Back', () => layoutPanel(path, app)) +
        primary('Back Up and Apply', () => run('apply', id), 'check', !changes.length)
    )
  }
  panel(
    'Layout backups',
    select(['Code', 'Cursor'], app, (x) => layoutPanel(path, x)) +
      '<p>Close Visual Studio Code or Cursor first. Only supported numeric and Boolean display settings from standard JSON are saved. Comments and trailing commas are unsupported. Daily backups run while the vault is unlocked.</p>' +
      pathText(plan?.error || '') +
      '<div class="row">' +
      primary('Back Up Now', () => run('save'), 'archive') +
      btn(plan ? 'Stop Daily Backups' : 'Enable Daily Backup', () => run(plan ? 'stop' : 'daily'), 'clock') +
      '</div>' +
      versions
        .map((x) =>
          line(
            esc(x.path) +
              '<br><small>' +
              esc(new Date((x.created + 978307200) * 1000).toLocaleString()) +
              '</small>',
            btn('Preview', () => preview(x.id), 'eye')
          )
        )
        .join('')
  )
}
async function editMovie(mount) {
  const file = await pick('file', false, undefined, mount + '\\')
  if (!file) return
  const src =
    'file:///' +
    file
      .replaceAll('\\', '/')
      .split('/')
      .map((v, i) => (i ? encodeURIComponent(v) : v))
      .join('/')
  panel(
    'Edit Movie',
    '<video controls src="' +
      esc(src) +
      '"></video><div class="row">' +
      field('Start (s)', 'startTime', '0', 'number') +
      field('End (s)', 'endTime', '', 'number') +
      '</div><small>Creates a new WebM clip in real time. Keep this window open during playback. Up to 10 minutes per clip.</small>',
    primary('Save Clip…', capture, 'scissors'),
    760
  )
  const video = $('dialog video')
  video.onloadedmetadata = () => {
    $('#endTime').value = Math.min(600, video.duration).toFixed(2)
  }
  async function capture() {
    const start = +val('startTime'),
      end = +val('endTime')
    if (
      !Number.isFinite(video.duration) ||
      end > video.duration + 0.01 ||
      start < 0 ||
      end <= start ||
      end - start > 600
    )
      throw Error('Choose a valid range up to 10 minutes.')
    const folder = await pick()
    if (!folder) return
    video.pause()
    video.currentTime = start
    if (video.seeking) await new Promise((r) => video.addEventListener('seeked', r, { once: true }))
    const stream = video.captureStream()
    if (!stream.getVideoTracks().length) throw Error('This movie format cannot be captured.')
    const recorder = new MediaRecorder(stream, { mimeType: 'video/webm', videoBitsPerSecond: 3000000 })
    const data = []
    let total = 0,
      aborted = false
    const stop = () => {
      if (recorder.state === 'recording') recorder.stop()
      video.pause()
    }
    const cancel = () => {
      aborted = true
      stop()
    }
    modal.addEventListener('close', cancel, { once: true })
    recorder.ondataavailable = (e) => {
      data.push(e.data)
      total += e.data.size
      if (total > 256 * 1024 * 1024) cancel()
    }
    recorder.onstop = async () => {
      modal.removeEventListener('close', cancel)
      stream.getTracks().forEach((track) => track.stop())
      if (aborted || !modal.open) {
        if (total > 256 * 1024 * 1024) fail(Error('Clip exceeded 256 MiB. Choose a shorter interval.'))
        return
      }
      try {
        const buffer = await new Blob(data).arrayBuffer()
        const path = await call('clip', { folder, buffer })
        closeDialog()
        await call('reveal', { path })
      } catch (e) {
        fail(e)
      }
    }
    video.ontimeupdate = () => {
      if (video.currentTime >= end) stop()
    }
    video.onended = stop
    video.onerror = cancel
    video.controls = false
    $('dialog .buttons').innerHTML = btn('Cancel recording', closeDialog)
    $('dialog small').textContent = 'Recording… Keep this window open.'
    recorder.start(1000)
    try {
      await video.play()
    } catch (e) {
      cancel()
      throw e
    }
  }
}

function cloudSuggestion(items) {
  const x = spacePlan.candidate(items, state.locations, state.accounts)
  const disk = currentData().volume
  if (!x || !disk || !x.path.toUpperCase().startsWith(disk.name.toUpperCase() + '\\')) return ''
  return (
    '<div class="row cloud-suggestion">' +
    icon('cloud-upload') +
    '<div class="grow clip"><b>Compare cloud space for ' +
    esc(disk.name) +
    '</b> · ' +
    bytes(disk.free) +
    ' free<br><small>' +
    esc(x.name) +
    ' · unchanged for 90+ days · up to ' +
    bytes(x.allocated) +
    ' more after emptying the Recycle Bin</small></div>' +
    btn('Quick Actions', () => quickActions(x), 'circle-dot') +
    '</div>'
  )
}

function quickActions(x, readSpace = () => call('cloud', { method: 'capacity' })) {
  const root = currentData()?.items.includes(x) && !currentData()?.profile ? currentData().root : undefined
  const clipboard = async (text, what) => {
    await call('clipboard', { text })
    if ($('#copyStatus')) $('#copyStatus').textContent = what + ' copied'
  }
  const canFit =
    !x.linked && x.size > 0 && x.size <= 8 * 1024 * 1024 && ['jpg', 'jpeg', 'png'].includes(x.ext)
  const context =
    x.ext === 'pdf'
      ? 'PDF'
      : ['exe', 'msi', 'msix', 'msixbundle', 'appx', 'appxbundle'].includes(x.ext)
        ? 'Application'
        : x.kind
  const specialized = canFit
    ? 'Fit image'
    : context === 'Application'
      ? 'Applications'
      : context === 'PDF'
        ? 'PDF tools'
        : ['Video', 'Audio'].includes(x.kind)
          ? 'Convert'
          : 'Copy name'
  const catalog = [
    ['Preview', 'eye', () => preview(x)],
    ['Explorer', 'folder', () => call('reveal', x)],
    ['Explain file', 'info', () => explainFile(x)],
    ...(context === 'Application'
      ? [
          [
            'Applications',
            'layout-grid',
            () => {
              closeDialog()
              return navigate('Applications')
            },
          ],
        ]
      : []),
    [
      'Keep Offline',
      'pin',
      () =>
        confirmAction(
          'Keep a snapshot?',
          pathText(x.path) + '<p>Copy the file to read-only offline storage on this PC.</p>',
          'Keep Offline',
          () => perform('offline', { paths: [x.path] }, 'Offline copy verified')
        ),
    ],
    [
      'Nearby sharing',
      'share-2',
      () =>
        confirmAction(
          'Share through Windows?',
          pathText(x.path) +
            '<p>Floppy will select this file in Explorer. Use Share, choose the nearby device and check the recipient before sending. You cannot revoke a received copy.</p>',
          'Select in Explorer',
          () => call('reveal', x)
        ),
    ],
    ['Copy path', 'link', () => clipboard(x.path, 'Path')],
    ['Organize', 'folder-cog', () => organizePanel([x], undefined, undefined, dir(x.path))],
    ['Copy name', 'text-cursor', () => clipboard(x.name, 'Name')],
    ['Review copy', 'copy', () => reviewCopy([x], root)],
    ['Add to shelf', 'layers', () => addShelf([x])],
    ['Favorites', 'star', () => favoriteFolders([x])],
    ['Terminal', 'terminal', () => call('terminal', x)],
    [
      'Create ZIP',
      'archive',
      async () => {
        const folder = await pick()
        if (folder) await perform('zipFiles', { items: [x], folder })
      },
    ],
    ...(studioSelection([x]) ? [['Studio', 'wand-sparkles', () => studio([x])]] : []),
    ...(canFit
      ? [
          ['Fit image', 'image', () => fitImage(x)],
          ['Read text', 'scan-text', () => readResult(x, 'OCR')],
        ]
      : []),
    ...(context === 'PDF'
      ? [
          ['PDF tools', 'files', () => studio([x])],
          ['Copy text', 'scan-text', () => readResult(x, 'OCR')],
        ]
      : []),
    ...(['Video', 'Audio'].includes(context) ? [['Convert', 'film', () => mediaPanel([x])]] : []),
  ]
  const { pinned, action, menu } = wheelCommands(
    context,
    catalog,
    () => quickActions(x, readSpace),
    () => fileMenu([x], !currentData()?.items.includes(x))
  )
  const wheel = [
    ...new Set([...pinned(), 'Preview', 'Explorer', 'Copy path', 'Organize', specialized, 'Review copy']),
  ].slice(0, 6)
  panel(
    'Quick Actions',
    '<div class="clip" title="' +
      esc(x.path) +
      '"><b>' +
      esc(x.name) +
      '</b><br><small>' +
      esc(x.path) +
      '</small></div>' +
      '<div class="file-plan"><div class="action-wheel"><strong>' +
      bytes(x.size) +
      '</strong>' +
      wheel.map(action).join('') +
      '</div><section id="cloudFit" class="stack gap"></section></div>' +
      '<small role="status" id="copyStatus"></small>',
    ['Add to shelf', studioSelection([x]) ? 'Studio' : 'Explain file']
      .filter((name) => !wheel.includes(name))
      .map(action)
      .join('') +
      btn('All actions…', () => menu(), 'search') +
      btn('Done', closeDialog),
    730
  )
  wheelCancel()
  const box = $('#cloudFit')
  function show(report) {
    const choices = spacePlan.rank(state.accounts, x.size, report, Date.now(), x.size, [x], state.activity)
    const local = spacePlan.local(x, state.locations, state.accounts)
    const ready = local && choices.length && x.size > 0
    const note =
      !local || !x.size
        ? 'Choose a nonempty local file outside managed folders.'
        : !choices.length
          ? 'Connect a cloud account to compare space. Local folders are excluded.'
          : report?.unavailable
            ? 'Waiting for Cloud Drive status. Recheck before moving.'
            : report?.letter
              ? 'A clean drive will pause during a reviewed move and reconnect afterward.'
              : report?.pending
                ? 'Wait for pending saves before moving.'
                : 'Leave ' +
                  bytes(spacePlan.reserve(x.size)) +
                  ' in reserve. A verified move leaves a shortcut. The original still takes space in the Recycle Bin.'
    box.innerHTML =
      '<h3>Move to cloud</h3><p>' +
      note +
      '</p>' +
      (ready && report
        ? '<div class="fit-list">' +
          choices
            .map(({ account, free, fits, policy, queued, reason, matches }, i) => {
              const detail = !policy
                ? account.recoveryOnly
                  ? 'Recovery only'
                  : 'Set personal policy in Cloud Drive'
                : free == null
                  ? 'Space unavailable'
                  : bytes(free) +
                    ' free' +
                    (queued ? ' · ' + bytes(queued) + ' queued' : '') +
                    (fits ? '' : ' · too little space')
              return (
                '<div class="row fit-option"><div class="grow clip" title="' +
                esc(account.name) +
                '"><b>' +
                esc(account.name) +
                '</b><br><small>' +
                detail +
                '</small></div>' +
                (matches.length ? btn('Recheck…', () => recheckUpload(matches[0])) : '') +
                (fits
                  ? btn('Review…', () => confirmCloudMove([x], account, root, true), '', i ? '' : 'primary')
                  : '') +
                (i === 0 && fits ? '<small class="green">' + esc(reason) + '</small>' : '') +
                '</div>'
              )
            })
            .join('') +
          '</div>'
        : '') +
      '<div class="row wrap">' +
      (ready ? btn(report ? 'Recheck' : 'Compare space', compare, 'cloud') : '') +
      btn('Cloud Drive', () => navigate('Cloud Drive'), 'hard-drive') +
      '</div>'
    icons()
    sweep()
  }
  async function compare() {
    if (busy) throw Error('Finish the current operation first.')
    busy = true
    const stop = () => call('cloud', { method: 'stopCapacity' })
    modal.addEventListener('close', stop, { once: true })
    box.innerHTML = '<p>Checking cloud space…</p>' + btn('Stop', stop)
    try {
      const report = await readSpace()
      if (modal.open && box.isConnected) show(report)
    } catch (e) {
      if (modal.open && box.isConnected) {
        show()
        fail(e)
      }
    } finally {
      modal.removeEventListener('close', stop)
      busy = false
    }
  }
  show()
}

let copiedFiles = []
function wheelCommands(context, catalog, back, more) {
  const recipes = new Map(catalog.map(([name, ic, fn]) => [name, { ic, fn }]))
  const pinned = () => (state.settings.pinnedActions?.[context] || []).filter((name) => recipes.has(name))
  const invoke = async (name) => {
    const recent = [name, ...(state.settings.recentActions || []).filter((n) => n !== name)].slice(0, 6)
    setting('recentActions', recent).catch(fail)
    return recipes.get(name).fn()
  }
  const action = (name) => btn(name, () => invoke(name), recipes.get(name).ic)
  const menu = (value = '') => {
    const update = () => {
      const query = $('#recipeQuery').value.toLowerCase()
      const names = [...new Set([...pinned(), ...(state.settings.recentActions || []), ...recipes.keys()])]
      $('#recipeList').innerHTML =
        names
          .filter((name) => recipes.has(name) && name.toLowerCase().includes(query))
          .map((name) => {
            const pin = pinned().includes(name)
            return line(
              action(name) + (state.settings.recentActions?.includes(name) ? ' <small>Recent</small>' : ''),
              btn(
                pin ? 'Unpin' : 'Pin',
                async () => {
                  const values = pin ? pinned().filter((n) => n !== name) : [...pinned(), name]
                  if (values.length > 6) throw Error('Unpin another action first.')
                  await setting('pinnedActions', { ...state.settings.pinnedActions, [context]: values })
                  update()
                },
                'pin'
              )
            )
          })
          .join('') || '<p role="status">No matching commands.</p>'
      icons()
      sweep()
    }
    panel(
      context + ' actions',
      field('Search commands', 'recipeQuery', value, 'search') + '<div id="recipeList"></div>',
      btn('Back to wheel', back) + (more ? btn('More file tools…', more) : '')
    )
    $('#recipeQuery').oninput = update
    $('#recipeQuery').onkeydown = (e) => {
      if (e.key === 'Enter') {
        e.preventDefault()
        $('#recipeList button')?.click()
      }
    }
    update()
    $('#recipeQuery').focus()
  }
  return { pinned, action, menu }
}
function wheelCancel() {
  const cancel = $('.action-wheel strong')
  cancel.setAttribute('role', 'button')
  cancel.setAttribute('aria-label', 'Cancel')
  cancel.tabIndex = 0
  cancel.onclick = closeDialog
  cancel.onkeydown = (e) => {
    if (['Enter', ' '].includes(e.key)) closeDialog()
  }
}
function outsideWheel(e) {
  if (e.target !== modal || !modal.querySelector('.action-wheel')) return
  const b = modal.getBoundingClientRect()
  if (e.clientX < b.left || e.clientX > b.right || e.clientY < b.top || e.clientY > b.bottom) closeDialog()
}
modal.addEventListener('pointerdown', outsideWheel)
modal.addEventListener('pointerup', outsideWheel)

function starterWheel() {
  const go = (fn) => () => {
    closeDialog()
    return fn()
  }
  const catalog = [
    [
      'Choose files…',
      'files',
      async () => {
        const paths = await pick('file', true)
        if (paths.length) showShellSelection(await call('selection', { paths, quick: true }))
      },
    ],
    ['Scan folder', 'folder', go(chooseScan)],
    ['Shelf', 'layers', go(shelfPanel)],
    ['New QR', 'qr-code', () => template('QR')],
    ['Screenshot', 'camera', capturePanel],
    ['Invoice', 'file-text', () => invoiceEditor()],
    ['Studio', 'wand-sparkles', go(() => navigate('Studio'))],
    ['Commands', 'search', go(palette)],
    ['Try samples', 'folder-open', go(sampleFiles)],
    ...(state.settings.clips ? [['Clipboard', 'clipboard', clipboardPanel]] : []),
  ]
  const { action, menu, pinned } = wheelCommands('Starter', catalog, starterWheel)
  const choices = [...new Set([...pinned(), ...catalog.map((row) => row[0])])]
  panel(
    'Quick Actions',
    '<div class="action-wheel"><strong>Cancel</strong>' + choices.slice(0, 6).map(action).join('') + '</div>',
    choices.slice(6, 8).map(action).join('') +
      btn('All actions…', () => menu(), 'search') +
      btn('Done', closeDialog)
  )
  wheelCancel()
}

function selectionWheel(items, external = false, target) {
  if (!target && !items.length) return starterWheel()
  if (!target && items.length === 1) return quickActions(items[0])
  if (!target && items.length > 20) return fileMenu(items, external)
  const canStudio = !target && studioSelection(items)
  const sameFolder = !target && items.every((x) => dir(x.path) === dir(items[0].path))
  const context = target
    ? 'Folder'
    : items.every((x) => x.kind === items[0].kind)
      ? 'Multiple ' + items[0].kind
      : 'Mixed'
  const copy = async (text) => {
    await call('clipboard', { text })
    if ($('#copyStatus')) $('#copyStatus').textContent = 'Copied'
  }
  const more = () => fileMenu(items, external)
  const open = async () => {
    const fresh = await call('directory', target)
    if (fresh.identity !== target.identity || fresh.volume !== target.volume) throw Error('Folder changed.')
    await navigate('Files')
    await scanFolder(target.path)
  }
  const back = () => selectionWheel(items, external, target)
  const catalog = target
    ? [
        ['Open in Files', 'scan-search', open],
        ['Show in Explorer', 'folder', () => call('reveal', target)],
        ['Copy path', 'copy', () => copy(target.path)],
        ['New folder…', 'folder-plus', () => newFolder(target)],
        ['Copy name', 'text-cursor', () => copy(base(target.path))],
        [
          'Details',
          'info',
          async () => {
            const fresh = await call('directory', target)
            if (fresh.identity !== target.identity || fresh.volume !== target.volume)
              throw Error('Folder changed.')
            panel(
              'Folder details',
              pathText(target.path) +
                '<p>Volume ' +
                esc(fresh.volume) +
                '</p><small>Folder identity ' +
                esc(fresh.identity) +
                '</small>',
              btn('Back to wheel', back)
            )
          },
        ],
      ]
    : [
        [
          'Review copy',
          'copy',
          () => reviewCopy(items, external || currentData()?.profile ? undefined : currentData()?.root),
        ],
        ['Add to shelf', 'layers', () => addShelf(items)],
        [
          'Create ZIP',
          'archive',
          async () => {
            const folder = await pick()
            if (folder) await perform('zipFiles', { items, folder })
          },
        ],
        ['Copy paths', 'link', () => copy(items.map((x) => x.path).join('\r\n'))],
        ...(canStudio ? [['Studio', 'wand-sparkles', () => studio(items)]] : []),
        ...(sameFolder
          ? [['Organize', 'folder-cog', () => organizePanel(items, undefined, undefined, dir(items[0].path))]]
          : []),
        ['Favorites', 'star', () => favoriteFolders(items)],
        ['Copy names', 'text-cursor', () => copy(items.map((x) => x.name).join('\r\n'))],
        ['Review files', 'files', more],
      ]
  const { pinned, action, menu } = wheelCommands(context, catalog, back, target ? undefined : more)
  const names = [...new Set([...pinned(), ...catalog.map((x) => x[0])])]
  const summary = target
    ? pathText(target.path) + '<p>The folder is scanned only when opened in Files.</p>'
    : '<b>' +
      items.length +
      ' files · ' +
      bytes(items.reduce((n, x) => n + x.size, 0)) +
      '</b><div class="scroll" style="max-height:165px">' +
      items.map((x) => pathText(x.path)).join('') +
      '</div>' +
      (canStudio ? '' : '<small>Studio needs compatible document, image or media formats.</small>') +
      (sameFolder ? '' : '<small>Organize requires one source folder.</small>')
  panel(
    target ? 'Folder actions' : 'Quick Actions',
    '<div class="file-plan"><div class="action-wheel"><strong>' +
      (target ? 'Folder' : items.length + ' files') +
      '</strong>' +
      names.slice(0, 6).map(action).join('') +
      '</div><section class="stack gap">' +
      summary +
      '</section></div><small role="status" id="copyStatus"></small>',
    names.slice(6, 8).map(action).join('') +
      btn('All actions…', () => menu(), 'search') +
      btn('Done', closeDialog),
    730
  )
  wheelCancel()
}
function showShellSelection(result) {
  return selectionWheel(result.files || [], true, result.directory)
}
function newFolder(target) {
  panel(
    'New folder',
    pathText(target.path) + field('Folder name', 'newFolderName', 'New folder'),
    btn('Cancel', closeDialog) +
      primary(
        'Create folder',
        async () => {
          const path = await call('makeFolder', { ...target, name: val('newFolderName') })
          panel(
            'Folder created',
            pathText(path),
            btn('Done', closeDialog) + primary('Show in Explorer', () => call('reveal', { path }), 'folder')
          )
        },
        'folder-plus'
      )
  )
  $('#newFolderName').select()
}
async function fileShortcut(event, key) {
  const data = currentData()
  if (!data || !$('#rows') || event.target.closest('input,textarea,select,[contenteditable]') || modal.open)
    return
  const cmd = event.ctrlKey || event.metaKey
  if (!cmd && key === 'escape' && selected.size) {
    event.preventDefault()
    selected.clear()
    anchor = undefined
    filterRows()
    return
  }
  if (!cmd && key === 'backspace') {
    event.preventDefault()
    if (stack.length) return restoreMap(stack.pop().previous)
    if (query || subset || filter !== 'All') {
      query = ''
      subset = null
      filter = 'All'
      render()
    } else if (locationItem) await navigate('Files')
    else if (page !== 'Overview') await navigate('Overview')
    return
  }
  if (!cmd || event.altKey || busy) return
  if (key === 'n' && event.shiftKey) {
    event.preventDefault()
    const path = data.profile ? await pick() : data.root
    if (path) newFolder(await call('directory', { path }))
  } else if (key === 'c' && !event.shiftKey && selected.size && !window.getSelection().toString()) {
    event.preventDefault()
    const files = [...selected].map(({ path, identity }) => ({ path, identity }))
    await call('copySelection', { files })
    if (!sys.windows) copiedFiles = files
    toast(files.length + ' files copied. Press Ctrl+V to review the destination.')
  } else if (key === 'v' && !event.shiftKey) {
    event.preventDefault()
    const files = await call('readSelection', { files: copiedFiles })
    reviewCopy(files, undefined, data.profile ? undefined : data.root)
  }
}
