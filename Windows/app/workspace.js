let disks = [],
  mapMode = 'Bubbles'
async function loadDisks() {
  disks = await call('volumes')
  sidebar()
}
async function selectDisk(v) {
  await setting('pinnedDisk', v.id)
  await navigate('Free Up Space')
  await scanFolder(v.path)
}
async function sampleFiles() {
  closeDialog()
  await navigate('Files')
  await scanFolder(await call('sample'))
}
async function profileScan() {
  const folders = await call('profile')
  const selected = new Set(folders.filter((x) => x.local).map((x) => x.path))
  panel(
    'Scan your folders',
    '<p>Read file metadata on this PC. Network, redirected cloud and inaccessible folders stay unmeasured. Content search is a separate choice.</p>' +
      folders
        .map((x) =>
          x.local
            ? toggle(x.path, true, (on) => (on ? selected.add(x.path) : selected.delete(x.path)))
            : pathText(x.path + ' · skipped')
        )
        .join(''),
    btn('Cancel', closeDialog) +
      primary('Scan selected', async () => {
        if (!selected.size) throw Error('Choose a folder.')
        await navigate('Files')
        await scanProfileRoots([...selected])
      })
  )
}
// A refresh must stay inside the set of known folders accepted by the user.
// The common home path is a display label, never a recursive scan target.
async function scanProfileRoots(roots) {
  const request = ++scanRequest
  const list = [],
    seen = new Set()
  let skipped = 0
  for (const path of roots) {
    if (request !== scanRequest) return
    try {
      const data = await call('scan', { path })
      skipped += data.skipped
      for (const x of data.items)
        if (!seen.has(x.identity)) {
          seen.add(x.identity)
          list.push(x)
        }
    } catch (e) {
      if (/Stopped|Cancelled/.test(e.message)) throw e
      skipped++
    }
  }
  if (request !== scanRequest) return
  scanData = {
    profile: true,
    roots,
    root: sys.home,
    items: list,
    skipped,
    total: list.reduce((n, x) => n + x.allocated, 0),
  }
  selected = new Set(list.filter((x) => x.selected))
  subset = null
  if (!state.settings.id) await setting('measure', false)
  render()
}
function getStarted() {
  panel(
    'Where should Floppy look?',
    '<p>Start with a disposable invoice, screenshot and video, or choose folders on this PC. A scan reads file metadata. Nothing moves without review.</p>' +
      btn('Try sample files', sampleFiles, 'file-image') +
      btn('Choose folder…', chooseScan, 'folder') +
      btn('Review profile folders…', profileScan, 'user'),
    btn('Maybe later', closeDialog)
  )
}
async function showPlan(id) {
  await loadDisks()
  const v = disks.find((d) => d.id === (typeof id === 'string' ? id : scanData?.volume?.id)) || disks[0]
  if (!v) throw Error('No local volume is ready.')
  const data = await call('room', { id: v.id, items: scanData?.items || [] })
  const chosen = new Set(data.selected)
  const roots = data.nativeRoots || []
  const connected = (account) => roots.some((r) => r.account === account.id && r.connected)
  let report
  function draw() {
    const observed = state.care.find((x) => x.id === 'space-' + v.id)
    const items = data.files.filter((x) => chosen.has(x.identity))
    const nativeDownloads = data.nativeDownloads || []
    const plan = spacePlan.plan(v, items, [...data.downloads, ...nativeDownloads])
    const accounts = spacePlan.rank(
      state.accounts,
      plan.upload,
      report,
      Date.now(),
      items.reduce((s, x) => Math.max(s, x.size), 0),
      items,
      state.activity
    )
    const change = async () => {
      await call('volumeTarget', { id: v.id, value: Math.round(Number(val('roomTarget')) * 1e9) })
      await showPlan(v.id)
    }
    const checkSpace = async () => {
      const el = $('#roomResults')
      el.textContent = 'Checking accounts…'
      report = await call('cloud', { method: 'capacity' })
      if (el.isConnected) draw()
    }
    panel(
      'Make room on ' + v.name,
      '<div class="row wrap">' +
        select(
          disks.map((x) => x.name),
          v.name,
          (name) => showPlan(disks.find((x) => x.name === name).id)
        ) +
        '<b class="grow">' +
        esc(v.label) +
        ' · ' +
        bytes(v.free) +
        ' free</b>' +
        field('Goal in GB', 'roomTarget', +(spacePlan.target(v) / 1e9).toFixed(3), 'number') +
        btn('Set target', change) +
        '</div><div class="row wrap">' +
        toggle('Alert after 3 minutes below target', v.alerts, async (enabled) => {
          await call('pressure', { id: v.id, enabled })
          await showPlan(v.id)
        }) +
        (v.alerts
          ? btn(v.quietUntil > Date.now() ? 'Resume alerts' : 'Snooze 24 hours', async () => {
              await call('pressure', { id: v.id, enabled: true, snooze: !(v.quietUntil > Date.now()) })
              await showPlan(v.id)
            })
          : '') +
        (v.history.length
          ? '<details><summary>Free space history · ' +
            v.history.length +
            ' readings</summary>' +
            v.history
              .slice(-24)
              .reverse()
              .map((x) => line(esc(new Date(x.time).toLocaleString()), bytes(x.free)))
              .join('') +
            '</details>'
          : '') +
        '</div>' +
        '<section class="card indent">' +
        bar((100 * plan.maximum) / spacePlan.target(v), 'var(--green)') +
        (observed
          ? line(
              'Last observed change · ' + date(observed.time),
              bytes(observed.before) + ' → ' + bytes(observed.after) + ' free'
            )
          : '') +
        line('After removing eligible clean downloads', bytes(plan.intermediate)) +
        line('Still in the Recycle Bin after a move', bytes(plan.pending)) +
        line('<b>At most after bin release</b>', '<b>' + bytes(plan.maximum) + '</b>') +
        (plan.gap ? '<p>' + bytes(plan.gap) + ' still needed to reach your target.</p>' : '') +
        '<small>Estimates only. A copy keeps the original. Floppy never empties the bin to reach your goal.</small></section>' +
        (data.downloads.length
          ? line(
              'WinFsp cache · ' + bytes(spacePlan.plan(v, [], data.downloads).clean),
              btn('Remove downloads…', () =>
                confirmAction(
                  'Release clean local data?',
                  '<p>Online files stay in place. The driver skips open or changed files.</p>',
                  'Release',
                  () => cloudAction('release', { entries: data.downloads })
                )
              )
            )
          : '') +
        [...Map.groupBy(nativeDownloads, (x) => x.account)]
          .map(([id, entries]) => {
            const name = state.accounts.find((a) => a.id === id)?.name || 'Cloud Files'
            return line(
              esc(name) + ' · ' + bytes(spacePlan.plan(v, [], entries).clean),
              btn('Release ' + entries.length + ' downloads…', () =>
                confirmAction(
                  'Free local space on ' + name + '?',
                  '<p>Only complete, clean, unpinned files are eligible. Floppy checks each revision and keeps the cloud file. Opening a released file needs the connection again.</p>' +
                    entries.map((x) => pathText(x.name)).join(''),
                  'Release downloads',
                  () =>
                    perform(
                      'cloud',
                      { method: 'nativeRelease', id, grant: entries[0].grant, entries },
                      'Downloads released',
                      () => showPlan(v.id)
                    )
                )
              )
            )
          })
          .join('') +
        line(
          '<b>Finished files</b><br><small>At least 100 MB and idle for 90 days. Access dates can be incomplete. Uncheck to keep here.</small>',
          btn('Scan folder…', async () => {
            closeDialog()
            await chooseScan()
            if (scanData) await showPlan()
          })
        ) +
        '<details><summary>Choose by folder</summary>' +
        [...Map.groupBy(data.files, (x) => dir(x.path))]
          .map(([path, list]) =>
            line(
              pathText(path) + bytes(list.reduce((s, x) => s + x.allocated, 0)),
              btn('Keep here', () => {
                list.forEach((x) => chosen.delete(x.identity))
                draw()
              }) +
                btn('Select group', () => {
                  list.forEach((x) => chosen.add(x.identity))
                  draw()
                })
            )
          )
          .join('') +
        '</details>' +
        '<div class="scroll" style="max-height:185px">' +
        (data.files
          .map((x) =>
            line(
              toggle(x.name + ' · ' + bytes(x.allocated), chosen.has(x.identity), (on) => {
                on ? chosen.add(x.identity) : chosen.delete(x.identity)
                draw()
              }) + pathText(dir(x.path)),
              btn('Never suggest', async () => {
                await excludeFiles([x])
                await showPlan(v.id)
              })
            )
          )
          .join('') || '<p>No qualifying files on this disk in the current scan.</p>') +
        '</div>' +
        line(
          '<b>Choose a destination</b><br><small>' +
            bytes(plan.upload) +
            ' to copy · ' +
            bytes(plan.traffic) +
            ' of cloud traffic for a verified copy' +
            (roots.length ? ' · A native move reads the copy once more.' : '') +
            '</small>',
          btn('Check accounts', checkSpace, 'refresh-cw', '', !items.length)
        ) +
        '<div id="roomResults">' +
        (data.letter
          ? '<p>After confirmation, Floppy can pause the whole drive and reconnect it after verification. Close files in Explorer first.</p>'
          : '') +
        (report
          ? accounts
              .map(({ account: a, free, queued, policy, fits, estimate, reason, matches }) =>
                line(
                  '<b>' +
                    esc(a.label || a.name) +
                    '</b> · ' +
                    esc(a.owner) +
                    '<br><small>' +
                    (!policy
                      ? a.recoveryOnly
                        ? 'Recovery only'
                        : 'Personal files blocked'
                      : free == null
                        ? 'Quota unavailable'
                        : bytes(free) +
                          ' free · ' +
                          bytes(queued) +
                          ' reserved' +
                          (a.maxFile && items.some((x) => x.size > a.maxFile)
                            ? ' · exceeds file limit'
                            : !fits
                              ? ' · too little headroom'
                              : ' · ' + bytes(spacePlan.reserve(plan.upload)) + ' safety margin')) +
                    (fits
                      ? ' · ' +
                        esc(reason) +
                        (estimate
                          ? ' · about ' + Math.ceil(estimate / 60000) + ' min at last verified speed'
                          : ' · time unknown')
                      : '') +
                    '</small>' +
                    matches
                      .map((j) => btn('Recheck ' + base(j.source) + '…', () => recheckUpload(j)))
                      .join(''),
                  fits
                    ? btn('Copy…', () => planReview(items, a.id, false, v.id)) +
                        (v.recycle
                          ? !roots.length || connected(a)
                            ? btn(connected(a) ? 'Move to Cloud Files…' : 'Move…', () =>
                                planReview(items, a.id, true, v.id)
                              )
                            : '<small>Connect Cloud Files on this account to move.</small>'
                          : '')
                    : ''
                )
              )
              .join('') || '<p>Connect a personal account in Cloud Drive.</p>'
          : '') +
        data.all
          .filter((x) => x.id !== v.id)
          .map((x) =>
            line(
              esc(x.name + ' ' + x.label) + ' · ' + bytes(x.free) + ' free',
              btn(
                'Copy to folder…',
                async () => {
                  const folder = await pick('folder', false, null, x.path)
                  if (folder) await planReview(items, null, false, v.id, folder)
                },
                'hard-drive',
                '',
                !items.length || x.free < plan.upload + spacePlan.reserve(plan.upload)
              )
            )
          )
          .join('') +
        '</div>',
      btn('Cloud Drive', () => navigate('Cloud Drive'), 'cloud') + btn('Done', closeDialog),
      700
    )
  }
  draw()
}
async function planReview(items, id, move, volume, folder, outputs, previous) {
  const j = await call('reviewPlan', { items, id, move, volume, folder, outputs, previous })
  if (Number.isInteger(j.locked)) {
    const x = items[j.locked]
    const file = { path: x.path, identity: x.identity }
    const owners = await call('lockOwners', file).catch(() => [])
    const skip = (_, i) => i !== j.locked
    return panel(
      'File in use',
      pathText(x.path) +
        '<p>Save your work and close the file. Retry checks the entire plan again. Skipping leaves this original in place.</p>' +
        (owners
          .map((o) =>
            line(
              esc(o.name),
              o.key ? btn('Open app', () => call('lockOwners', { ...file, key: o.key }), 'external-link') : ''
            )
          )
          .join('') || '<p>Windows could not identify a window using this file.</p>'),
      btn('Cancel', closeDialog) +
        btn('Skip', () =>
          items.length === 1
            ? closeDialog()
            : planReview(items.filter(skip), id, move, volume, folder, outputs?.filter(skip), previous)
        ) +
        primary(
          'Try again',
          () => planReview(items, id, move, volume, folder, outputs, previous),
          'refresh-cw'
        )
    )
  }
  const rename = () =>
    panel(
      'Destination names',
      '<p>Keep each extension. Changing a name refreshes the destination and quota review.</p>' +
        j.files.map((x, i) => line(pathText(x.path), field('Copy name', 'name' + i, x.output))).join(''),
      btn('Cancel', closeDialog) +
        primary('Check destinations', () =>
          planReview(
            items,
            id,
            move,
            volume,
            folder,
            j.files.map((x, i) => val('name' + i)),
            previous
          )
        )
    )
  const verb = move ? 'Move and keep shortcut' : 'Copy and verify'
  confirmAction(
    verb + '?',
    line(
      '<b>' +
        esc(j.account?.label ? j.account.label + ' · ' + j.account.name : j.account?.name || j.folder) +
        '</b>',
      bytes(j.size)
    ) +
      j.files.map((x) => pathText(x.path) + pathText('→ ' + x.to)).join('') +
      btn('Edit names…', rename, 'pencil') +
      (j.pause
        ? '<p><b>Pause ' +
          esc(j.pause) +
          ' for all accounts?</b> Close open files first. After saves finish, Floppy will disconnect the whole drive, recheck quota, transfer the files and try to remount. If it cannot reconnect, use Cloud Drive.</p>'
        : '') +
      '<p>' +
      (j.destination
        ? 'After verification, Floppy will create placeholders in ' +
          esc(j.destination.folder) +
          ' and leave shortcuts before moving originals to the Recycle Bin. Verification reads the cloud copy twice. Keep the account connected to open online files.'
        : move
          ? 'After full verification the originals go to the Recycle Bin. Reopening needs an internet connection and Floppy mounted at ' +
            esc(j.letter) +
            '. Keep a separate offline copy before travelling.'
          : 'All originals stay in place. Each copy is read back before verification.') +
      '</p>',
    verb,
    () =>
      perform('place', { token: j.token }, 'Verified', async () => {
        if (scanData && !scanData.profile) await scanFolder(scanData.root)
        await navigate('Activity')
      }),
    move
  )
}
function accountPolicy(a) {
  panel(
    a.name,
    '<p>Personal files can only be placed in accounts you identify as personal. A work account stays out of suggestions.</p>' +
      field('Display name · Explorer keeps ' + a.name, 'displayName', a.label || a.name) +
      select(
        a.detected === 'Work'
          ? ['Unassigned', 'Work', 'Blocked']
          : ['Unassigned', 'Personal', 'Work', 'Blocked'],
        a.owner || 'Unassigned',
        () => {},
        'owner'
      ) +
      '<label><input id="preferred" type="checkbox" ' +
      (a.preferred ? 'checked' : '') +
      '> Prefer for personal files</label>' +
      field('Maximum file in MB · 0 for no additional limit', 'fileLimit', (a.maxFile || 0) / 1e6, 'number'),
    btn('Cancel', closeDialog) +
      primary('Save policy', () =>
        perform('accountPolicy', {
          id: a.id,
          value: val('owner'),
          label: val('displayName'),
          maxFile: Math.round(+val('fileLimit') * 1e6),
          preferred: $('#preferred').checked,
        })
      )
  )
}
async function providerReview(id, path) {
  const r = await call('cloud', { method: 'cleanup', id, path })
  const copy =
    pathText(path) +
    '<p>' +
    esc(r.ownership) +
    ' · ' +
    bytes(r.size) +
    '. This affects the provider and connected devices. Local free space is unchanged. Quota may stay in use.</p>'
  if (!r.action)
    return panel(
      'Cloud file',
      copy + '<p>This provider cannot confirm a safe change. Review in the provider app.</p>',
      ['Drime', 'pCloud'].includes(state.accounts.find((a) => a.id === id)?.provider)
        ? btn('Open provider website ↗', () => call('providerSite', { id }), 'external-link')
        : btn('Done', closeDialog)
    )
  const label = r.action === 'trash' ? 'Move to provider trash' : 'Delete permanently'
  confirmAction(
    label + '?',
    copy + (r.action === 'delete' ? '<p>This operation may be irreversible.</p>' : ''),
    label,
    () => cloudAction('cleanup', { id, path, token: r.token }),
    true
  )
}
function uploadRows() {
  return state.uploads
    .map(
      (j) =>
        '<section class="card indent">' +
        line(
          '<h3>' +
            esc(j.phase) +
            ' · ' +
            esc(base(j.source)) +
            '</h3>' +
            pathText(j.path) +
            '<small>' +
            bytes(j.size) +
            ' · Original retained' +
            (j.until > Date.now() ? ' · Retry after ' + esc(new Date(j.until).toLocaleString()) : '') +
            '</small>',
          btn('Show original', () => call('reveal', { path: j.source })) +
            btn('Dismiss…', () =>
              confirmAction(
                'Stop tracking this copy?',
                pathText(j.path) + '<p>The original, checkpoint and any remote bytes stay in place.</p>',
                'Dismiss',
                () => cloudAction('forgetUpload', { id: j.id })
              )
            ) +
            primary(
              'Resume',
              () => cloudAction('resumeUpload', { id: j.id }),
              'play',
              busy || j.until > Date.now() || state.accounts.some((x) => x.id === j.account && x.recoveryOnly)
            )
        ) +
        '</section>'
    )
    .join('')
}
async function excludeFiles(items) {
  await setting('exclude', [...new Set([...(state.settings.exclude || []), ...items.map((x) => x.path)])])
  scanData.items = scanData.items.filter(
    (x) => !items.includes(x) && !state.settings.exclude.includes(x.path)
  )
  selected.clear()
  subset = null
  closeDialog()
  render()
}
async function libraryTools() {
  const d = currentData()
  const items = selected.size ? [...selected] : d.items
  const index = async () => {
    const persist = $('#rememberOCR').checked
    const files = items.filter((x) => !x.linked).slice(0, 500)
    closeDialog()
    toast('Reading local text and images…', false, true)
    try {
      const origins = await call('origins', { items: files }),
        texts = await call('suggest', { files, index: true, persist })
      if (currentData() !== d) return
      files.forEach((x, i) => {
        x.origin = origins[i]
        x.text = texts[i]
      })
      group = 'Source'
      render()
      toast(files.length + (persist ? ' saved to the search library' : ' files indexed for this scan'))
    } finally {
      if ($('footer button')?.textContent === 'Stop') $('footer').hidden = true
    }
  }
  const changes = d.changes
  panel(
    'Library and review',
    '<p>Read up to 500 selected files on this PC. Source comes from download metadata and may be unknown. Choose whether to save the text for future searches.</p><label><input type="checkbox" id="rememberOCR"> Save encrypted search text and source labels on this PC</label>' +
      btn('Search saved text…', () => savedSearch(), 'search') +
      btn('Index text, OCR and sources', index, 'scan-text') +
      btn(
        'Recent changes · 7 days',
        () => {
          subset = d.items.filter((x) => x.modified >= Date.now() - 7 * 864e5)
          sort = 'Modified'
          query = ''
          filter = 'All'
          group = 'None'
          closeDialog()
          render()
        },
        'history'
      ) +
      (!d.profile ? btn('Collections…', collectionPanel, 'folders') : '') +
      btn('Capture gallery', () => gallery(items), 'images') +
      btn('Similar media', () => similarMedia(items), 'scan-search') +
      (changes
        ? btn(
            'Compare scans',
            () =>
              panel(
                'Since the previous scan',
                Object.entries(changes)
                  .map(
                    ([key, list]) =>
                      '<h3>' +
                      { added: 'New', missing: 'No longer seen', changed: 'Changed' }[key] +
                      ' · ' +
                      list.length +
                      '</h3>' +
                      list.slice(0, 100).map(pathText).join('')
                  )
                  .join('')
              ),
            'history'
          )
        : '') +
      btn('Exclude selected files', () => excludeFiles([...selected]), 'eye-off', '', !selected.size) +
      btn(
        'Forget scan and revoke access',
        async () => {
          for (const path of d.roots || [d.root]) await call('forgetLibrary', { path })
          copiedFiles = []
          selected.clear()
          scanData = null
          visible = []
          subset = null
          query = ''
          await navigate('Files')
        },
        'folder-lock'
      ),
    btn('Done', closeDialog)
  )
}
function gallery(items) {
  const files = items.filter((x) => x.kind === 'Images' && /screen|capture|snip/i.test(x.path)).slice(0, 60)
  panel(
    'Captures',
    files.length
      ? '<div class="gallery">' +
          files
            .map(
              (x, i) =>
                '<button data-do="' +
                bind(() => quickActions(x)) +
                '"><img id="capture' +
                i +
                '" alt="">' +
                esc(x.name) +
                '</button>'
            )
            .join('') +
          '</div>'
      : 'No screenshot or capture names found.',
    btn('Done', closeDialog),
    740
  )
  ;(async () => {
    for (const [i, x] of files.entries()) {
      const el = $('#capture' + i)
      if (!el) return
      const result = await call('inspect', x)
      if (result.image) el.src = result.image
    }
  })().catch(fail)
}
function chips(q) {
  const localDate = (ms) => new Date(ms - new Date(ms).getTimezoneOffset() * 60000).toISOString().slice(0, 10)
  const parts = [
    q.kind,
    q.source ? 'source:' + q.source : '',
    q.after ? 'after:' + localDate(q.after) : '',
    q.before ? 'before:' + localDate(q.before) : '',
  ].filter(Boolean)
  return parts
    .map((s, i) =>
      btn(
        s,
        () => {
          query = parts
            .filter((_, k) => k !== i)
            .concat(q.text)
            .join(' ')
          $('#search').value = query
          filterRows()
          $('#search').focus()
        },
        'x',
        'flat'
      )
    )
    .join('')
}
function palette() {
  if (modal.open) return
  const items = $('#rows') ? [...selected] : []
  const actions = [
    ...(!items.length ? [['Quick Actions', starterWheel]] : []),
    ['Scan folder', chooseScan],
    ['Review plan', showPlan],
    [
      'Search files',
      async () => {
        await navigate('Files')
        $('#search')?.focus()
      },
    ],
    ['Open shelf', shelfPanel],
    ['Try sample files', sampleFiles],
    ['Scan profile', profileScan],
    ...(items.length
      ? [
          ['Review copy', () => reviewCopy(items)],
          ['Organize selection', () => organizePanel(items)],
          ['Add to shelf', () => addShelf(items)],
          ['Favorite folders', () => favoriteFolders(items)],
          [
            'Create ZIP',
            async () => {
              const folder = await pick()
              if (folder) await perform('zipFiles', { items, folder })
            },
          ],
          ...(studioSelection(items) ? [['Studio', () => studio(items)]] : []),
          ...(items.length <= 20 ? [['Quick Actions', () => selectionWheel(items)]] : []),
        ]
      : []),
    ...(items.length === 1 ? [['Preview', () => preview(items[0])]] : []),
    ...Object.keys(scenes)
      .filter((s) => s !== 'Location')
      .map((s) => [s, () => navigate(s)]),
  ]
  panel(
    'Commands',
    '<input type="search" aria-label="Find command" id="commands" placeholder="Find an action or page"><div class="stack" id="commandRows"></div>'
  )
  const search = $('#commands')
  search.oninput = () => {
    $('#commandRows').innerHTML = actions
      .filter(([name]) => name.toLowerCase().includes(search.value.toLowerCase()))
      .map(([name, fn]) =>
        btn(name, () => {
          closeDialog()
          return fn()
        })
      )
      .join('')
    sweep()
  }
  search.onkeydown = (e) => {
    if (e.key === 'Enter') {
      e.preventDefault()
      e.stopPropagation()
      $('#commandRows button')?.click()
    }
  }
  search.oninput()
  search.focus()
}
async function addShelf(items) {
  await call('shelf', { items })
  await refresh()
  shelfPanel()
}
function shelfPanel() {
  panel(
    'File shelf',
    '<p>Drag a path to another app, or choose Actions. Drops follow the receiving app’s move or copy rules.</p>' +
      state.shelf
        .map((x) =>
          line(
            '<div draggable="true" data-shelf="' + esc(x.id) + '">' + pathText(x.path) + '</div>',
            btn('Actions', async () => {
              const [item] = await call('files', { paths: [x.path] })
              if (item?.identity !== x.identity)
                throw Error('File moved or changed. Remove and add the new file.')
              quickActions(item)
            }) +
              btn('Relink…', async () => {
                const path = await pick('file')
                if (!path) return
                const [item] = await call('files', { paths: [path] })
                if (item.identity !== x.identity) throw Error('Choose the same unmodified file.')
                await addShelf([item])
              }) +
              btn('Terminal', () => call('terminal', x)) +
              btn('Remove', async () => {
                await call('shelf', { remove: x.id })
                await refresh()
                shelfPanel()
              })
          )
        )
        .join(''),
    btn('Keep on top', () => call('onTop', { value: true })) +
      btn('Release', () => call('onTop', { value: false })) +
      primary('Add files…', async () => {
        const paths = await pick('file', true)
        if (paths.length) await addShelf(await call('files', { paths }))
      })
  )
  modal.querySelectorAll('[data-shelf]').forEach(
    (el) =>
      (el.ondragstart = (e) => {
        e.preventDefault()
        call('shelfDrag', { id: el.dataset.shelf }).catch(fail)
      })
  )
}
function inspector(items, data) {
  if (!items.length) {
    const count = Map.groupBy(data.items, (x) => x.kind)
    return (
      '<h2>In this scan</h2>' +
      pathText(data.root) +
      line('Total files', String(data.items.length)) +
      line('Skipped', String(data.skipped)) +
      [...count]
        .map(([kind, files]) => line(esc(kind), bytes(files.reduce((s, x) => s + x.allocated, 0))))
        .join('') +
      '<p>Select a file to inspect its source, storage and available actions.</p>'
    )
  }
  if (items.length > 1)
    return (
      '<h2>' +
      items.length +
      ' selected</h2>' +
      line('Logical size', bytes(items.reduce((s, x) => s + x.size, 0))) +
      items
        .slice(0, 50)
        .map((x) => pathText(x.name))
        .join('')
    )
  const x = items[0]
  return (
    '<h2>' +
    esc(x.name) +
    '</h2>' +
    pathText(dir(x.path)) +
    line('Kind', esc(x.kind)) +
    line('Logical size', bytes(x.size)) +
    line(x.allocationKnown ? 'On disk' : 'Logical estimate', bytes(x.allocated)) +
    line('Modified', date(x.modified)) +
    line('Download source', esc(x.origin || 'Unknown')) +
    '<p>Source metadata can identify a site. It does not identify a sender.</p>' +
    '<div class="row wrap">' +
    btn('Preview', () => preview(x), 'eye') +
    btn('Add to shelf', () => addShelf(items), 'layers') +
    '</div>' +
    (x.text ? '<h3>Local text</h3><pre>' + esc(x.text.slice(0, 650)) + '</pre>' : '')
  )
}
function collectionPanel() {
  const data = currentData()
  const views = state.collections.filter((v) => v.path === data.root)
  panel(
    'Collections',
    '<p>Keep a named selection in this scan folder. Changed or missing files stay out. Forgetting the folder clears its collections.</p>' +
      views
        .map((v) =>
          line(
            esc(v.name),
            btn('Open', () => {
              const ids = new Set(v.ids)
              subset = data.items.filter((x) => ids.has(x.identity))
              filter = 'All'
              query = ''
              group = 'None'
              closeDialog()
              render()
              toast(subset.length + ' of ' + v.ids.length + ' current files')
            }) +
              btn('Forget', async () => {
                await call('collection', { remove: v.id })
                await refresh()
                collectionPanel()
              })
          )
        )
        .join('') +
      field('Collection name', 'viewName'),
    primary(
      'Save ' + selected.size + ' selected',
      async () => {
        await call('collection', { name: val('viewName'), path: data.root, items: [...selected] })
        await refresh()
        collectionPanel()
      },
      'star',
      !selected.size || selected.size > 500
    )
  )
}
function favoriteFolders(items) {
  const choose = async (folder, moveFiles) => {
    const args = { items, folder, moveFiles }
    const confirmed = await call('favoriteReview', args)
    const verb = moveFiles ? 'Move' : 'Copy'
    confirmAction(
      verb + ' to favorite?',
      confirmed.plan.map((x) => pathText(x.path) + pathText('→ ' + x.target)).join('') +
        (moveFiles
          ? '<p>Move on this disk. Undo from Activity requires the exact output and an empty original path.</p>'
          : '<p>Originals stay in place. Each copy is verified.</p>'),
      verb,
      () => perform('favoriteReview', { ...args, confirmed }, 'Completed', () => navigate('Activity'))
    )
  }
  panel(
    'Favorite folders',
    '<p>Connected local folders are available here. Use Copy across disks.</p>' +
      state.locations
        .filter((x) => x.type === 'Folder')
        .map((x) =>
          line(
            pathText(x.path),
            btn('Copy…', () => choose(x.path, false)) + btn('Move…', () => choose(x.path, true))
          )
        )
        .join(''),
    primary('Add folder…', async () => {
      const path = await pick()
      if (!path) return
      if (state.locations.some((x) => x.path === path))
        throw Error('Already connected. Choose another folder.')
      await call('connect', { path, type: 'Folder' })
      await refresh()
      favoriteFolders(items)
    })
  )
}
async function savedSearch(query = '') {
  const { rows, count, total, unavailable } = await call('searchText', { query })
  panel(
    'Search saved text',
    field('Words, source or date', 'savedQuery', query) +
      '<small>' +
      count +
      ' matches in ' +
      total +
      ' indexed files · ' +
      unavailable +
      ' unavailable or changed. Showing up to 100.</small>' +
      rows
        .map((x) =>
          line(
            pathText(x.path) + esc(x.origin),
            btn('Reveal', () => call('reveal', { path: x.path }), 'folder')
          )
        )
        .join(''),
    btn('Clear saved text…', () =>
      confirmAction(
        'Clear the search library?',
        '<p>Remove all saved text and source labels from this PC. Original files stay in place.</p>',
        'Clear saved text',
        async () => {
          await call('clearText')
          for (const x of scanData?.items || []) {
            delete x.origin
            delete x.text
          }
          render()
        }
      )
    ) + primary('Search', () => savedSearch(val('savedQuery')), 'search'),
    700
  )
  $('#savedQuery').onkeydown = (e) => {
    if (e.key === 'Enter') {
      e.preventDefault()
      savedSearch(val('savedQuery')).catch(fail)
    }
  }
  $('#savedQuery').focus()
}
