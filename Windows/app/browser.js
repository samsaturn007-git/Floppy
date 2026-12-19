let scanRequest = 0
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
async function scanFolder(path, drive = false) {
  const request = ++scanRequest
  scanning = true
  try {
    const data = await call('scan', { path, drive })
    if (request !== scanRequest) return
    if (drive) {
      if (locationItem?.path === path) driveData = data
    } else {
      scanData = data
      if (state.settings.scan !== false && path.startsWith(sys.home)) await setting('last', path)
    }
    if ((drive && locationItem?.path === path) || (!drive && ['Free Up Space', 'Organize'].includes(page))) {
      selected.clear()
      subset = null
      query = ''
      render()
      toast(data.items.length + ' files found · ' + data.skipped + ' skipped')
    } else if (page === 'Overview') render()
  } finally {
    if (request === scanRequest) scanning = false
    if ($('#scanning')) render()
  }
}
async function chooseScan() {
  const folder = await pick()
  if (!folder) return
  if (!['Free Up Space', 'Organize'].includes(page)) await navigate('Free Up Space')
  resetBrowser()
  await scanFolder(folder)
}
async function chooseCopy() {
  const paths = await pick('file', true)
  if (paths.length) reviewCopy(await call('files', { paths }))
}
function reviewCopy(files, root) {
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
    if (!driveData && !loading) {
      loading = true
      scanFolder(x.path, true).finally(() => (loading = false))
    }
    return driveData
      ? fileBrowser()
      : '<div class="stack">' + hero(x.name, pathText('')) + pathText(x.path) + disconnect + '</div>'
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
    '<div class="center"><section class="card grow">' +
    hero(title) +
    '<div class="stack" style="padding:22px 24px"><div class="muted">' +
    esc(copy) +
    '</div><div class="row wrap">' +
    buttons +
    '</div></div></section></div>'
  )
}
const currentData = () => (locationItem ? driveData : scanData)
function fileBrowser() {
  const data = currentData(),
    organize = page === 'Organize'
  if (!data)
    return empty(
      scanning ? 'Scanning folder…' : organize ? 'Organize your files' : 'Find large files',
      'Choose a local folder. Scanning reads file metadata and keeps all originals.',
      primary('Choose Folder…', chooseScan, 'folder', scanning) + '<span id="scanning"></span>'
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
      locationItem?.name || base(data.root),
      '<b>' + items.length + ' files · ' + bytes(size) + ' on disk</b>',
      true
    ) +
    '<div class="bar row">' +
    button +
    (locationItem ? '' : btn('Migration…', migration, 'folder-input')) +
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
    select(['Group', 'Kind', 'Folder', 'Month'], group, (x) => {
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
    btn('Select All', () => {
      selected = new Set(visible)
      filterRows()
    }) +
    '</div><div class="card scroll grow"><table><thead><tr>' +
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
    '</tr></thead><tbody id="rows"></tbody></table></div><div id="fileActions"></div></div>'
  )
}
function matchText(x, q) {
  return q
    .toLowerCase()
    .trim()
    .split(/\s+/)
    .every((s) =>
      /^[<>]\d+(\.\d+)?$/.test(s)
        ? s[0] === '>'
          ? x.size > +s.slice(1) * 1e6
          : x.size < +s.slice(1) * 1e6
        : (x.name + ' ' + x.kind + ' ' + x.path + ' ' + date(x.modified)).toLowerCase().includes(s)
    )
}
function filterRows() {
  const d = currentData(),
    items = subset || d.items
  $('#search').oninput = (e) => {
    query = e.target.value
    filterRows()
  }
  const groupFor = (x) =>
    group === 'Kind'
      ? x.kind
      : group === 'Folder'
        ? dir(x.path)
        : group === 'Month'
          ? new Date(x.modified).toISOString().slice(0, 7)
          : ''
  visible = items
    .filter((x) => (filter === 'All' || filter === x.kind) && matchText(x, query))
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
        '<tr data-index="' +
        count +
        '" class="' +
        (selected.has(x) ? 'selected' : '') +
        '" title="' +
        esc(x.path) +
        '"><td>' +
        icon('file-text') +
        esc(x.name) +
        '</td><td>' +
        x.kind +
        '</td><td>' +
        date(x.access) +
        '</td><td>' +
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
  rows.ondblclick = () => preview([...selected][0])
  selectionActions()
}
function selectionActions() {
  const items = [...selected],
    d = currentData(),
    org = page === 'Organize'
  $('#fileActions').innerHTML =
    '<div class="row wrap"><div class="grow"><b>' +
    (items.length ? items.length + ' selected' : visible.length + ' of ' + d.items.length + ' files') +
    ' · ' +
    d.skipped +
    ' skipped</b><br><small>Press Space to preview a file.</small></div>' +
    btn('Inspect', () => preview(items[0]), 'info', '', items.length !== 1) +
    btn('More…', () => fileMenu(items), 'ellipsis', '', !items.length) +
    primary(
      org ? 'Preview Changes' : 'Review Copy',
      () => (org ? organizePanel(items) : reviewCopy(items, d.root)),
      org ? 'eye' : 'copy',
      !items.length
    ) +
    '</div>'
  icons()
  sweep()
}
function fileMenu(items) {
  const paths = items.map((x) => x.path)
  panel(
    'Review ' + paths.length + ' files',
    btn('Review Copy', () => reviewCopy(items, currentData().root), 'copy') +
      btn('Organize…', () => organizePanel(items), 'folder-cog') +
      btn('Keep Offline', () => perform('offline', { paths }, 'Offline copies verified'), 'pin') +
      btn('Move to Cloud Drive…', () => cloudMove(items), 'cloud-upload') +
      btn('Move to Recycle Bin…', () => trash(items), 'trash-2')
  )
}
function trash(items) {
  confirmAction(
    'Move to Recycle Bin?',
    items.map((x) => pathText(x.path)).join('') +
      '<p>There may be no backup. Deletions from sync folders can propagate. Remote drives may not support recovery.</p>',
    'Recycle',
    async () => {
      await perform('trash', { items }, 'Sent to Recycle Bin', () => {})
      if (currentData()) await scanFolder(currentData().root, !!locationItem)
    },
    true
  )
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
  const files = subset || currentData().items
  confirmAction(
    'Compare file contents?',
    '<p>Reading matching sizes can download synced files. Review each pair before removing anything.</p>',
    'Find Duplicates',
    () =>
      perform('duplicates', { files }, null, (groups) => {
        panel(
          'Duplicate files',
          groups
            .map(
              (g) =>
                '<div class="card indent"><b>' +
                g.length +
                ' copies · ' +
                bytes(g[0].size) +
                '</b>' +
                g
                  .map((x) =>
                    line(
                      pathText(x.path),
                      btn('Review Pair', () =>
                        pair(
                          x,
                          g.find((y) => y !== x)
                        )
                      )
                    )
                  )
                  .join('') +
                '</div>'
            )
            .join('') || 'No identical files found.'
        )
      })
  )
}
function pair(a, b) {
  panel(
    'Review Pair',
    '<h3>Keep</h3>' +
      pathText(b.path) +
      '<h3>Send to Recycle Bin</h3>' +
      pathText(a.path) +
      '<small>Matching SHA-256</small>' +
      pathText(a.hash),
    btn('Swap', () => pair(b, a)) +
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
      'Use Rules ' +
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
            { changes, base: explorerRoot || job?.path || currentData()?.root },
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
