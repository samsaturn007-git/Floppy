const handoff = (label, name, ic = 'external-link') => btn(label, () => call('desktopAction', { name }), ic)
let careLevel = 'Standard'
function carePage() {
  const last = state.care.find((x) => x.id === 'last'),
    rule = state.care.find((x) => x.id === 'rule')
  const repair = (name, why) =>
    btn(name + '…', () =>
      confirmAction(name + '?', '<p>' + why + '</p>', 'Continue', () =>
        perform(
          'repair',
          { name },
          name === 'Refresh icons'
            ? 'Explorer was asked to refresh icons. Check the affected folder.'
            : 'Windows completed the request'
        )
      )
    )
  return (
    '<div class="stack">' +
    hero('PC care') +
    feature(
      'activity',
      'System status',
      'Check memory, running apps, startup times and Windows Security.',
      primary('Inspect status', () => healthPanel(), 'activity') +
        btn('Status widget', () => call('widget'), 'panels-top-left') +
        btn('Startup shortcuts', startupPanel, 'power') +
        btn('Startup impact', async () => {
          const { rows, summary } = await call('startupImpact')
          panel(
            'Startup impact',
            '<p>Recent slow application starts reported by Windows Diagnostics. These events cover affected boots only. Times overlap and cannot be added.</p>' +
              summary
                .map((x) =>
                  line(
                    esc(x.name) + ' · ' + x.count + ' reports',
                    x.median +
                      ' ms median · ' +
                      x.worst +
                      ' ms slowest' +
                      (x.delay != null ? ' · ' + x.delay + ' ms peak delay' : '')
                  )
                )
                .join('') +
              '<details open><summary>Reported starts over the last 30 days</summary>' +
              (rows
                .map((x) =>
                  line(
                    esc(x.name) + ' · ' + date(x.time),
                    esc(x.duration) + ' ms' + (x.delay != null ? ' · ' + esc(x.delay) + ' ms extra' : '')
                  )
                )
                .join('') || '<p>No readable startup delay events. See Startup apps in Task Manager.</p>') +
              '</details>',
            handoff('Task Manager', 'taskManager')
          )
        })
    ) +
    '<section class="card indent stack">' +
    line(
      utilityHeading('hard-drive', 'Storage review'),
      select(['Narrow', 'Standard', 'Advanced'], careLevel, (v) => {
        careLevel = v
        render()
      })
    ) +
    '<p>' +
    {
      Narrow: 'Browser caches by profile.',
      Standard: 'Browser and application caches.',
      Advanced:
        'Include developer stores, Docker and WSL, offline models, AI histories, mail, device backups, dumps and installers for inspection only.',
    }[careLevel] +
    ' Logins and browsing history stay untouched.</p>' +
    line(
      last
        ? 'Last review · ' + date(last.time) + ' · ' + bytes(last.bytes) + ' in cache folders'
        : 'No review yet',
      primary('Review now', careInventory, 'scan-search')
    ) +
    line(
      'Daily preview · ' +
        (rule?.enabled ? esc(rule.level) + ' · ' + esc(new Date(rule.next).toLocaleString()) : 'Off'),
      btn(rule?.enabled ? 'Turn off' : 'Schedule…', () =>
        panel(
          'Schedule preview?',
          '<p>' +
            careLevel +
            ' review after ' +
            esc(new Date(Date.now() + 86400000).toLocaleString()) +
            '. Wait for five idle minutes on AC power, unlocked with Floppy in the background. No files are removed. Manual review postpones the next run.</p>' +
            (state.settings.exclude || []).map(pathText).join('') +
            field('Notify at MB of cache or more', 'careThreshold', (rule?.threshold || 0) / 1e6, 'number'),
          primary(rule?.enabled ? 'Turn off' : 'Enable', () =>
            perform('scheduleCare', {
              level: careLevel,
              threshold: Math.round(+val('careThreshold') * 1e6),
              enabled: !rule?.enabled,
            })
          )
        )
      )
    ) +
    '</section>' +
    feature(
      'folder-git-2',
      'Project evidence',
      'Review dependency locks, source control and build activity for Node, Python, Rust, Gradle, .NET, Ruby, Go, Swift, PHP, Dart, Elixir, Deno, Terraform and Conan.',
      btn('Explain file…', async () => {
        const path = await pick('file')
        if (path) await explainFile({ path })
      }) +
        btn('Check project…', async () => {
          const path = await pick()
          if (path) {
            const result = await call('projectReview', { path })
            panel(
              'Project review',
              pathText(path) +
                '<p>' +
                esc(result.reason) +
                '</p><h3>Project directories</h3><small>Sizes include files that may be essential. No removal suggested.</small>' +
                result.storage
                  .map(
                    (x) =>
                      '<details><summary>' +
                      esc(x.name) +
                      ' · ' +
                      (x.size === null ? 'Unmeasured' : bytes(x.size) + ' · ' + x.skipped + ' skipped') +
                      '</summary>' +
                      (x.largest
                        ? '<p>' +
                          esc(x.warning) +
                          '</p><small>Largest direct children</small>' +
                          x.largest.map(([name, size]) => line(esc(name), bytes(size))).join('')
                        : 'Review access to this folder.') +
                      '</details>'
                  )
                  .join('')
            )
          }
        })
    ) +
    feature(
      'shield',
      'Developer and privacy review',
      'Inspect local Docker objects or check a single history file for sensitive patterns. No content is uploaded.',
      btn('Docker usage', dockerPanel) + btn('Review a history file…', historyAudit)
    ) +
    '<section class="card indent stack">' +
    utilityHeading('wrench', 'Windows maintenance') +
    '<div class="row wrap">' +
    btn('Installed apps', () => navigate('Applications'), 'layout-grid') +
    handoff('Store updates', 'updates') +
    btn('WinGet updates…', reviewUpdates, 'package-search') +
    btn('Package inventory', async () => packagePanel(await call('packageInventory'))) +
    handoff('Startup', 'startup') +
    btn('Maintenance settings…', () =>
      panel(
        'Windows maintenance',
        '<p>Review changes in Windows. Resetting an app can remove local data. Back up files and settings first.</p>' +
          handoff('Installed apps and repair options', 'repairApps') +
          handoff('Optional features', 'features') +
          handoff('Update history', 'windowsHistory') +
          handoff('Default apps', 'defaults') +
          handoff('Storage recommendations', 'storageReview')
      )
    ) +
    handoff('Troubleshoot', 'troubleshooting') +
    handoff('Optional updates', 'optionalUpdates') +
    handoff('Windows backup', 'backup') +
    repair(
      'Verify system files',
      'Windows will ask for elevation to run SFC verification. This can take several minutes. Review the Windows CBS log for details.'
    ) +
    repair(
      'Scan component store',
      'Run a DISM ScanHealth check. Windows requests elevation. This scan can take several minutes and does not apply repairs.'
    ) +
    btn('Browser profiles', async () => {
      const rows = await call('browserProfiles')
      panel(
        'Browser privacy',
        '<p>Only database sizes and modification dates are inspected. Use each browser’s privacy settings to manage history and cookies. Signing out can interrupt active sessions.</p>' +
          (rows
            .map((x) => line(esc(x.profile) + ' · ' + esc(x.kind), bytes(x.size) + ' · ' + date(x.modified)))
            .join('') || 'No supported profile databases found.'),
        handoff('Privacy settings', 'privacy')
      )
    }) +
    handoff('Delivery Optimization', 'delivery') +
    btn('Search settings…', () =>
      confirmAction(
        'Missing search results?',
        '<p>Review indexed locations in Windows Search settings before rebuilding an index. Rebuilding takes time and temporarily limits results.</p>',
        'Open settings',
        () => call('desktopAction', { name: 'search' })
      )
    ) +
    btn('Optimize Drives…', () =>
      confirmAction(
        'Review drive maintenance?',
        '<p>Windows can analyze fixed disks and choose the appropriate optimization for each drive. Check the last run and the schedule before starting a new one.</p>',
        'Open Optimize Drives',
        () => call('desktopAction', { name: 'optimize' })
      )
    ) +
    repair(
      'Refresh icons',
      'Ask Explorer to refresh file associations and icons if they look stale. This keeps your files, app choices and open windows intact.'
    ) +
    repair('DNS', 'Flush the DNS resolver cache if a recently changed site resolves to an old address.') +
    repair(
      'Check image',
      'Check the Windows component store if system updates fail. Windows will request elevation for DISM CheckHealth. No repair is applied.'
    ) +
    '</div></section></div>'
  )
}
async function applicationDetails(x) {
  const data = await call('applicationDetails', x)
  panel(
    x.name,
    line('Installer estimate', x.size ? bytes(x.size) : 'Unknown') +
      '<h3>Known cache folders</h3>' +
      (data.rows
        .map((row) =>
          line(
            esc(row.name) + ' · ' + (row.bytes == null ? 'Unknown' : bytes(row.bytes)) + pathText(row.path),
            row.status === 'Review cache' ? btn('Inspect', () => reviewCache(row)) : esc(row.status)
          )
        )
        .join('') || '<p>No dedicated cache identified.</p>') +
      '<h3>Running from this installation</h3>' +
      (data.helpers.map((row) => line(esc(row.name) + ' · ' + row.id, bytes(row.memory))).join('') ||
        '<p>No visible matches. Some paths may be unavailable.</p>') +
      '<h3>Startup entries</h3>' +
      (data.startup.map((name) => pathText(name)).join('') || '<p>No visible matches for this path.</p>') +
      '<p>Shared install folders can include other products. Open Task Manager and choose Startup apps to check the impact Windows measured.</p>',
    handoff('Task Manager', 'taskManager') + handoff('Startup apps', 'startup') + btn('Done', closeDialog),
    680
  )
}
async function removalStatus(item) {
  const { rows, reason } = await call('checkRemoval', item)
  panel(
    'Removal review',
    '<h3>' +
      esc(item.name) +
      '</h3>' +
      pathText([item.publisher, item.version].filter(Boolean).join(' · ')) +
      '<p>' +
      esc(reason) +
      '</p>' +
      rows
        .map((x) =>
          line(
            pathText(x.path) + esc(x.status),
            x.status === 'Review cache' ? btn('Inspect', () => reviewCache(x)) : ''
          )
        )
        .join(''),
    btn('Dismiss review', async () => {
      await call('checkRemoval', { id: item.id, discard: true })
      apps = null
      await navigate('Applications')
    }) + primary('Recheck', () => removalStatus(item), 'refresh-cw')
  )
}
async function healthPanel(pin, live = false, prior) {
  const s = await call('health', { pin })
  if (prior && (!prior.isConnected || !modal.open)) return
  const scroll = prior ? modal.scrollTop : 0
  const status = (x) => (x == null ? 'Unknown' : x ? 'On' : 'Off')
  panel(
    'System status',
    '<div id="healthSample"></div>' +
      line('Memory available', bytes(s.available) + ' / ' + bytes(s.total)) +
      line('Processor', s.cpu == null ? 'Unavailable' : s.cpu + '%') +
      line('Graphics', esc(s.gpu || 'Unavailable') + (s.gpuLoad == null ? '' : ' · ' + s.gpuLoad + '%')) +
      line('Disk activity', s.disk == null ? 'Unavailable' : bytes(s.disk) + '/s') +
      line('Network', s.network == null ? 'Unavailable' : bytes(s.network) + '/s') +
      line('Power', esc(s.power || 'Unavailable')) +
      (s.batteryHealth == null ? '' : line('Estimated battery health', s.batteryHealth + '%')) +
      (s.cycles == null ? '' : line('Battery cycles', s.cycles)) +
      line('Thermal zone', s.temperature == null ? 'Unavailable' : s.temperature + ' °C') +
      line('Battery', s.battery == null ? 'Unavailable' : s.battery + '%') +
      line('Windows Security · real-time protection', status(s.security?.RealTimeProtectionEnabled)) +
      '<h3>Largest working sets</h3>' +
      (s.pin
        ? line(
            'Watching ' + esc(s.pin),
            btn('Unpin', () => healthPanel('', live))
          )
        : '') +
      (s.top || [])
        .map((x) =>
          line(
            esc(x.ProcessName) + ' · ' + x.Id,
            bytes(x.WorkingSet64) +
              btn(
                s.pin === x.ProcessName ? 'Pinned' : 'Pin',
                () => healthPanel(x.ProcessName, live),
                '',
                '',
                s.pin === x.ProcessName
              )
          )
        )
        .join('') +
      '<details><summary>Recent readings · ' +
      s.samples.length +
      '</summary>' +
      s.samples
        .slice()
        .reverse()
        .map((x) =>
          line(
            esc(new Date(x.time).toLocaleTimeString()),
            (x.cpu == null ? 'Unknown' : x.cpu + '% CPU') + ' · ' + bytes(x.available) + ' free'
          )
        )
        .join('') +
      '</details>' +
      '<h3>Startup</h3>' +
      pathText(s.startup?.join(', ') || 'Unknown'),
    handoff('Open Windows Security', 'security') +
      btn('Refresh', () => healthPanel(undefined, live), 'refresh-cw') +
      btn(live ? 'Stop sampling' : 'Every 10 seconds', () => healthPanel(undefined, !live))
  )
  modal.scrollTop = scroll
  const el = $('#healthSample')
  if (live)
    setTimeout(() => {
      if (el.isConnected && modal.open) healthPanel(undefined, true, el).catch(fail)
    }, 10000)
}
async function careInventory() {
  await perform('careInventory', { level: careLevel }, null, (rows) => {
    panel(
      'Review storage',
      rows
        .map((x) =>
          line(
            '<b>' +
              esc(x.name) +
              '</b> · ' +
              (x.bytes == null ? 'Unknown' : bytes(x.bytes)) +
              pathText(x.path) +
              '<small>' +
              esc(x.status) +
              '</small>',
            x.status === 'Review cache'
              ? btn('Inspect', () => reviewCache(x))
              : btn('Show', () => call('reveal', x))
          )
        )
        .join('') || 'No supported locations found.',
      btn('Done', closeDialog),
      730
    )
  })
}
async function reviewCache(x) {
  const files = await call('cacheReview', x)
  const chosen = new Set()
  panel(
    x.name,
    '<p>Recognized cache files older than a week. Rebuilding may require a download. Close the application first.</p>' +
      (files
        .map((f) =>
          line(
            toggle(f.name, false, (on) => (on ? chosen.add(f) : chosen.delete(f))),
            bytes(f.allocated)
          )
        )
        .join('') || 'No eligible files.'),
    btn('Cancel', closeDialog) +
      btn('Review selected…', () => {
        if (!chosen.size || chosen.size > 20) throw Error('Choose 1–20 files.')
        confirmAction(
          'Recycle cache files?',
          [...chosen].map((f) => pathText(f.path)).join(''),
          'Recycle',
          () => perform('cacheReview', { path: x.path, items: [...chosen] }, 'Review recovery in Activity'),
          true
        )
      })
  )
}
function starterPage() {
  return (
    '<div class="stack">' +
    hero('Starter') +
    feature(
      'zap',
      'Quick Actions',
      'Search with Ctrl+Shift+P or choose a file for contextual commands.',
      primary('Commands', palette, 'search') +
        btn('Action wheel', starterWheel, 'circle-dot') +
        btn(
          'Choose file…',
          async () => {
            const path = await pick('file')
            if (path) quickActions((await call('selection', { paths: [path] })).files[0])
          },
          'file'
        ) +
        btn('Shelf', shelfPanel, 'layers')
    ) +
    '<section class="card indent stack">' +
    utilityHeading('clipboard', 'Clipboard') +
    '<p>Text stays in memory for 15 minutes or until you lock or sleep your PC. Sensitive text detection can miss items. Windows clipboard settings are separate.</p>' +
    line(
      toggle('Remember copied text in memory', state.settings.clips, async (v) => {
        await setting('clips', v)
        render()
      }),
      btn('History and paste queue', clipboardPanel, 'clipboard', '', !state.settings.clips)
    ) +
    (state.settings.clips
      ? line(
          field(
            'Exclude apps, comma separated',
            'excludeApps',
            (state.settings.clipExcluded || []).join(', ')
          ),
          btn('Apply', () =>
            setting(
              'clipExcluded',
              val('excludeApps')
                .toLowerCase()
                .split(',')
                .map((x) => x.trim())
            )
          )
        )
      : '') +
    '</section>' +
    '<section class="card indent stack">' +
    utilityHeading('monitor', 'Desktop') +
    '<div class="toolGroup"><h3>Capture</h3><div class="row wrap">' +
    handoff('Snipping Tool', 'snip', 'scissors') +
    btn('Window or display…', capturePanel, 'monitor') +
    btn(
      'Pick color',
      async () => {
        if (!window.EyeDropper) throw Error('Color picker unavailable.')
        const result = await new EyeDropper().open()
        panel(
          'Sampled color',
          pathText(result.sRGBHex),
          btn('Copy', () => call('clipboard', { text: result.sRGBHex }))
        )
      },
      'pipette'
    ) +
    '</div></div><div class="toolGroup"><h3>Display</h3><div class="row wrap">' +
    btn('Focus', () => overlay(false), 'moon') +
    btn('Cleaning screen', () => overlay(true), 'sparkles') +
    handoff('Stay awake 15 min', 'awake', 'sun') +
    handoff('End awake', 'sleep', 'moon') +
    '</div></div><div class="toolGroup"><h3>Windows</h3><div class="row wrap">' +
    handoff('Theme', 'theme', 'sun-moon') +
    handoff('Task view', 'overview', 'panels-top-left') +
    handoff('Emoji', 'emoji', 'smile') +
    handoff('Lock', 'lock', 'lock') +
    '</div></div><div class="toolGroup"><h3>Playback</h3><div class="row wrap">' +
    handoff('Mute', 'mute', 'volume-x') +
    handoff('Previous', 'previous', 'skip-back') +
    handoff('Play or pause', 'play', 'play') +
    handoff('Next', 'next', 'skip-forward') +
    '</div></div></section>' +
    feature(
      'shield',
      'Private integrations',
      'Review tabs with the optional browser companion. Review a mailbox only when you connect. Archive, restore and trash use separate confirmations.',
      handoff('Show Floppy Tabs', 'tabs') +
        btn('Review inbox…', inboxPanel, 'mail') +
        handoff('Mail app', 'mail') +
        handoff('Privacy settings', 'privacy') +
        handoff('Windows Security', 'security') +
        btn('Windows privacy controls…', () =>
          panel(
            'Windows privacy controls',
            '<p>Review permissions and sync in Windows Settings. Availability depends on Windows version and device policy.</p>' +
              [
                ['Clipboard history and sync', 'windowsClipboard'],
                ['Account info', 'privacyaccountinfo'],
                ['Activity history', 'privacyactivityhistory'],
                ['Contacts', 'privacycontacts'],
                ['Calendar', 'privacycalendar'],
                ['Email', 'privacyemail'],
                ['Documents', 'privacydocuments'],
                ['Pictures', 'privacypictures'],
                ['Videos', 'privacyvideos'],
                ['Automatic file downloads', 'privacyautomaticfiledownloads'],
                ['Camera', 'camera'],
                ['Microphone', 'microphone'],
                ['Location', 'location'],
                ['File system', 'filesystem'],
                ['Diagnostics', 'diagnostics'],
                ['Notifications', 'notifications'],
              ]
                .map(([label, name]) => handoff(label, name))
                .join('')
          )
        )
    ) +
    '</div>'
  )
}
async function overlay(clean) {
  if (sys.windows) return call('displayCover', { clean })
  const fullscreen = await call('cover', { active: true })
  const el = document.createElement('dialog')
  el.className = 'overlay'
  el.style.background = clean ? 'black' : '#121415bb'
  const exit = document.createElement('button')
  exit.textContent = 'Exit · Esc'
  exit.onclick = () => el.close()
  el.append(exit)
  document.body.append(el)
  el.showModal()
  const timer = setTimeout(() => el.close(), 60000)
  el.onclose = () => {
    clearTimeout(timer)
    el.remove()
    if (fullscreen) call('cover', { active: false }).catch(fail)
  }
}
async function clipboardPanel() {
  const act = (action, id) => call('clips', { action, id })
  const update = async (action, id) => {
    await act(action, id)
    await clipboardPanel()
  }
  const data = await act('list')
  panel(
    'Clipboard',
    (data.queue.length
      ? '<details open><summary>Paste order</summary>' +
        data.queue
          .map((id, i) =>
            line(
              i + 1 + '. ' + esc(data.items.find((x) => x.id === id).text.slice(0, 72)),
              btn('Earlier', () => update('earlier', id), '', '', i === 0) +
                btn('Later', () => update('later', id), '', '', i === data.queue.length - 1)
            )
          )
          .join('') +
        '</details>'
      : '') +
      '<div class="row wrap"><input type="search" aria-label="Search clipboard" id="clipQuery"  placeholder="Search recent text">' +
      select(['All', 'Text', 'Email', 'Link', 'Color'], 'All', () => filter(), 'clipKind') +
      '</div>' +
      data.items
        .sort((a, b) => +b.star - +a.star)
        .map(
          (x) =>
            '<div class="clipEntry" data-kind="' +
            esc(x.kind) +
            '">' +
            line(
              pathText(x.text),
              btn(x.star ? 'Unstar' : 'Star', () => update('star', x.id)) +
                (data.queue.includes(x.id)
                  ? btn('Remove from queue · ' + (data.queue.indexOf(x.id) + 1), () =>
                      update('dequeue', x.id)
                    )
                  : btn('Queue', () => update('queue', x.id))) +
                btn('Forget', () => update('forget', x.id)) +
                btn('Copy', () => act('copy', x.id))
            ) +
            '</div>'
        )
        .join('') +
      '<small>Copy the next item and paste it yourself with Ctrl+V.</small>',
    btn(data.paused ? 'Resume' : 'Pause', () => update('pause')) +
      btn('Clear queue', () => update('clearQueue'), '', '', !data.queue.length) +
      btn('Clear', () => update('clear')) +
      primary('Copy next · ' + data.queue.length, () => update('next'), 'clipboard', !data.queue.length)
  )
  const clipQuery = $('#clipQuery')
  const filter = () => {
    for (const el of modal.querySelectorAll('.clipEntry'))
      el.hidden =
        (val('clipKind') !== 'All' && el.dataset.kind !== val('clipKind')) ||
        !el.querySelector('.path').textContent.toLowerCase().includes(val('clipQuery').toLowerCase())
  }
  $('#clipQuery').oninput = filter
  const timer = setTimeout(
    () => {
      if (clipQuery.isConnected) closeDialog()
    },
    Math.max(1, Math.min(900000, ...data.items.map((x) => x.until - Date.now())))
  )
  modal.addEventListener('close', () => clearTimeout(timer), { once: true })
}
async function localOutcomes(action = 'status') {
  const data = await call('outcomes', { action })
  const show = (value) => (value == null ? 'Not measured' : String(value))
  panel(
    'Local trial counts',
    '<p>Count completed moves, mounted files read back successfully, verified restores and repeat file work in week four. Counts use local receipts from the time you start. No data is sent.</p>' +
      (data
        ? line('Completed moves', show(data.completedMoves)) +
          line('Reopened on drive', show(data.reopenedMoves)) +
          line('Verified restores', show(data.restoredMoves)) +
          line(
            'Week four repeat use',
            data.weekFourRepeat == null ? 'Pending' : data.weekFourRepeat ? 'Yes' : 'No'
          ) +
          '<p>One local trial cannot establish product demand. Purchases, refunds and support are unmeasured. Stopping clears the start date and counters. Your receipts and any exported reports stay available.</p>'
        : '<p>Off. You can export a local JSON report containing totals only. Access to files and recovery is unchanged.</p>'),
    btn('Done', closeDialog) +
      (data
        ? btn('Stop and clear', () => localOutcomes('stop')) +
          btn('Export counts…', async () => {
            const folder = await pick()
            if (folder)
              await perform('outcomes', { action: 'export', folder }, 'Saved totals', (path) =>
                call('reveal', { path })
              )
          })
        : primary('Start local counts', () => localOutcomes('start')))
  )
}
async function offerPanel(args = {}) {
  const r = await call('pilot', args)
  const seat = (platform, replace) =>
    btn(platform, () => offerPanel({ platform, replace }), 'monitor', '', r?.expired)
  panel(
    'Offer preview',
    '<p>Local simulation only. No charge or account changes. One-time price with a year of feature updates. Cloud storage is separate. Recovery and exports stay available.</p>' +
      (r
        ? '<h3>$' +
          r.price +
          ' · ' +
          r.devices.length +
          ' of ' +
          r.seats +
          ' devices</h3><p>Preview ends ' +
          date(r.until) +
          ' · offline grace through ' +
          date(r.grace) +
          '</p>' +
          r.devices
            .map((x, i) =>
              line(esc(x) + ' · Transfer to', seat('Windows', i) + (r.mixed ? seat('Mac', i) : ''))
            )
            .join('') +
          (r.devices.length < r.seats
            ? line('Assign sample device', seat('Windows') + (r.mixed ? seat('Mac') : ''))
            : '') +
          btn('Reset preview', () => offerPanel({ reset: true }))
        : btn('$19 · 2 Windows devices', () => offerPanel({ choice: 0 })) +
          btn('$29 · 3 mixed devices', () => offerPanel({ choice: 1 }))),
    btn('Local trial counts…', () => localOutcomes()) + btn('Done', closeDialog)
  )
}

async function inboxPanel() {
  const s = await call('inbox', { action: 'status' })
  if (s) return inboxReview(s)
  panel(
    'Review remote mail',
    '<p>Enter your provider’s trusted IMAP hostname. Floppy connects over TLS on port 993. Use an app password with permission to read mail. This session lasts up to 15 minutes and ends on lock or sleep.</p>' +
      field('IMAP hostname', 'imapHost') +
      field('Username', 'imapUser') +
      field('App password', 'imapPassword', '', 'password') +
      '<p>Read sender, subject, date, read and star status, size and unsubscribe headers from the latest 200 Inbox messages. No links open during a scan. Review an unsubscribe destination before opening it. Moves have a separate confirmation. Remote mail contributes no PC savings.</p>',
    handoff('Mail app', 'mail') +
      primary('Read headers', async () => {
        const args = {
          action: 'connect',
          host: val('imapHost'),
          user: val('imapUser'),
          password: $('#imapPassword').value,
        }
        $('#imapPassword').value = ''
        await perform('inbox', args, null, inboxReview)
      })
  )
}
function inboxReview(s) {
  const selected = new Set()
  const sessionMarker = '<span hidden data-mail="' + esc(s.token) + '"></span>'
  let group = 'Sender',
    filter = '',
    flag = 'Any status',
    age = 'Any age',
    size = 'Any size',
    folder = s.folders.includes('Archive') ? 'Archive' : s.folders[0] || 'Archive'
  const byId = new Map(s.rows.map((row) => [row.uid, row]))
  function updateSelection() {
    const sum = [...selected].reduce((n, id) => n + byId.get(id).size, 0)
    $('#mailCount').textContent = selected.size + ' of 20 selected · ' + bytes(sum) + ' remote mail'
    for (const check of modal.querySelectorAll('details input[type=checkbox]')) {
      check.checked = selected.has(Number(check.closest('label').previousElementSibling.dataset.mailUid))
      check.disabled = !check.checked && selected.size >= 20
    }
  }
  function filterRows() {
    filter = val('mailFilter')
    const term = filter.toLowerCase()
    let count = 0
    const now = Date.now()
    for (const block of modal.querySelectorAll('details')) {
      let matches = 0,
        total = 0
      for (const el of block.querySelectorAll('[data-mail-uid]')) {
        const x = byId.get(Number(el.dataset.mailUid))
        const hit =
          (x.subject + ' ' + x.sender).toLowerCase().includes(term) &&
          (flag === 'Any status' ||
            (flag === 'Starred'
              ? x.flagged === true
              : flag === 'Unstarred'
                ? x.flagged === false
                : x.read === (flag === 'Read'))) &&
          (age === 'Any age' || now - x.time >= (age === 'Over 30 days' ? 30 : 90) * 864e5) &&
          (size === 'Any size' || x.size >= (size === '1 MB or more' ? 1e6 : 1e7))
        el.closest('.line').hidden = !hit
        if (hit) {
          matches++
          count++
          total += x.size
        } else selected.delete(x.uid)
      }
      block.hidden = !matches
      block.querySelector('summary span').textContent = matches + ' · ' + bytes(total)
      if (term) block.open = !!matches
    }
    $('#mailMatches').textContent = count + (count === 1 ? ' matching message' : ' matching messages')
    updateSelection()
  }
  const key = (x) =>
    group === 'Read status'
      ? x.read == null
        ? 'Unknown'
        : x.read
          ? 'Read'
          : 'Unread'
      : group === 'Star'
        ? x.flagged == null
          ? 'Unknown'
          : x.flagged
            ? 'Starred'
            : 'Unstarred'
        : group === 'Sender'
          ? x.sender
          : group === 'Size'
            ? x.size >= 1e7
              ? '10 MB or more'
              : x.size >= 1e6
                ? '1–10 MB'
                : 'Under 1 MB'
            : Date.now() - x.time > 90 * 864e5
              ? 'Over 90 days'
              : Date.now() - x.time > 30 * 864e5
                ? '31–90 days'
                : 'Last 30 days'
  const review = async (undo) => {
    const r = await call('inbox', { action: 'review', token: s.token, ids: [...selected], folder, undo })
    panel(
      'Move remote mail?',
      sessionMarker +
        pathText(r.account) +
        pathText(r.source + ' → ' + r.destination) +
        r.rows.map((x) => line(esc(x.subject), esc(x.sender))).join('') +
        '<p>Changes sync to your mail account. Restore is available in this session while messages are retained and the provider returns their new IDs.</p>' +
        (r.trash
          ? '<label><input type="checkbox" id="trashConsent"> Move these messages to Trash for this account. The provider can purge them automatically.</label>'
          : ''),
      btn('Cancel', draw) +
        primary('Move ' + r.rows.length + ' messages', () =>
          perform(
            'inbox',
            { action: 'move', token: s.token, id: r.id, consent: !!$('#trashConsent')?.checked },
            null,
            inboxReview
          )
        )
    )
  }
  function draw() {
    panel(
      'Inbox · ' + s.account,
      sessionMarker +
        '<p>Header sample only · ' +
        s.rows.length +
        ' messages. Select up to 20. No links fetched. Closing the panel keeps the session until timeout.</p>' +
        '<div class="row wrap">Group by ' +
        select(['Sender', 'Age', 'Size', 'Read status', 'Star'], group, (v) => {
          group = v
          draw()
        }) +
        (s.folders.length > 0
          ? select(s.folders, folder, (v) => {
              folder = v
            })
          : 'Read only · use your mail app for changes') +
        '</div>' +
        btn('Refresh latest headers', async () =>
          inboxReview(await call('inbox', { action: 'refresh', token: s.token }))
        ) +
        (s.more
          ? btn('Load older headers', async () =>
              inboxReview(await call('inbox', { action: 'older', token: s.token }))
            )
          : '') +
        field('Filter sender or subject', 'mailFilter', filter) +
        '<div class="row wrap">' +
        select(
          ['Any status', 'Unread', 'Read', 'Starred', 'Unstarred'],
          flag,
          (v) => {
            flag = v
            filterRows()
          },
          'mailStatus'
        ) +
        select(
          ['Any age', 'Over 30 days', 'Over 90 days'],
          age,
          (v) => {
            age = v
            filterRows()
          },
          'mailAge'
        ) +
        select(
          ['Any size', '1 MB or more', '10 MB or more'],
          size,
          (v) => {
            size = v
            filterRows()
          },
          'mailSize'
        ) +
        '</div><small>Filtering clears hidden selections. Dates and sizes refer to messages on the server.</small>' +
        '<div role="status"><span id="mailMatches"></span> · <span id="mailCount"></span></div>' +
        btn('Clear selection', () => {
          selected.clear()
          updateSelection()
        }) +
        s.undo
          .map((x) =>
            line(
              esc(x.folder) + ' · ' + x.count,
              btn('Restore…', () => review(x.id))
            )
          )
          .join('') +
        [...Map.groupBy(s.rows, key)]
          .map(
            ([label, rows]) =>
              '<details><summary>' +
              esc(label) +
              ' · ' +
              '<span></span>' +
              '</summary>' +
              rows
                .map((x) =>
                  line(
                    '<span hidden data-mail-uid="' +
                      x.uid +
                      '"></span>' +
                      toggle(x.subject, selected.has(x.uid), (on) => {
                        if (on && selected.size < 20) selected.add(x.uid)
                        else selected.delete(x.uid)
                        updateSelection()
                      }) +
                      pathText(
                        (x.flagged ? 'Starred · ' : '') +
                          (x.read === false ? 'Unread · ' : '') +
                          x.sender +
                          ' · ' +
                          date(x.time) +
                          ' · ' +
                          bytes(x.size)
                      ) +
                      (x.unsubscribe
                        ? '<small>Unsubscribe destination · ' + esc(x.unsubscribe) + '</small>'
                        : ''),
                    x.unsubscribe
                      ? btn('Review link…', async () => {
                          const link = await call('inbox', {
                            action: 'destination',
                            token: s.token,
                            uid: x.uid,
                          })
                          const mail = /^mailto:/i.test(link.url)
                          panel(
                            'Unsubscribe destination',
                            sessionMarker +
                              pathText(x.sender) +
                              pathText(link.url) +
                              (mail
                                ? '<p>Opens a draft in the system mail app. Check the recipient before sending.</p>'
                                : '<p>Opening this address can identify you, change subscriptions or redirect to another site. Check the full address and sender first.</p>'),
                            btn('Back', draw) +
                              btn('Copy destination', () => call('clipboard', { text: link.url })) +
                              primary(mail ? 'Open draft' : 'Open in browser', async () => {
                                await call('inbox', { action: 'handoff', token: s.token, id: link.id })
                                draw()
                              })
                          )
                        })
                      : ''
                  )
                )
                .join('') +
              '</details>'
          )
          .join(''),
      btn('Disconnect', () => perform('inbox', { action: 'disconnect' }, 'Mailbox disconnected')) +
        handoff('Mail app', 'mail') +
        primary('Review selection…', () => review(), '', !(s.folders.length > 0)),
      760
    )
    $('#mailFilter').oninput = filterRows
    filterRows()
  }
  draw()
}
async function capturePanel() {
  const list = await call('capture')
  panel(
    'Capture one window or display',
    '<p>Choose a destination. Floppy takes the screenshot after the folder picker closes and saves a PNG up to 3840 × 2160. Minimized or protected windows may appear blank.</p>' +
      list
        .map((x) =>
          line(
            esc(x.name),
            btn('Capture…', async () => {
              const folder = await pick()
              if (folder)
                await perform('capture', { id: x.id, folder }, 'Screenshot saved', (path) =>
                  call('reveal', { path })
                )
            })
          )
        )
        .join('')
  )
}
async function startupPanel() {
  const { folder, items, disabled } = await call('startup', { action: 'list' })
  const change = (x, restore) =>
    confirmAction(
      restore ? 'Restore startup shortcut?' : 'Disable startup shortcut?',
      pathText(x.name) +
        '<p>Moves only this existing shortcut ' +
        (restore
          ? 'back to your Startup folder. It may launch at next sign-in.'
          : 'into Floppy’s data folder. The application stays installed. Restore it here before removing Floppy.') +
        '</p>',
      restore ? 'Restore' : 'Disable',
      () =>
        perform(
          'startup',
          {
            id: restore ? x.id : x.name,
            action: restore ? 'restore' : 'disable',
            identity: x.identity,
            hash: x.hash,
          },
          null,
          startupPanel
        )
    )
  panel(
    'Your startup shortcuts',
    pathText(folder) +
      items
        .map((x) =>
          line(
            esc(x.name),
            btn('Disable…', () => change(x, false))
          )
        )
        .join('') +
      '<h3>Disabled by Floppy</h3>' +
      disabled
        .map((x) =>
          line(esc(x.name), x.missing ? 'Check original folder' : btn('Restore…', () => change(x, true)))
        )
        .join(''),
    handoff('All startup apps', 'startup')
  )
}
async function dockerPanel() {
  const rows = await call('docker')
  panel(
    'Docker Desktop',
    '<p>Read-only local engine inventory. Layers may share space. Review dependencies in Docker before removing anything. Volumes can contain the only copy of application data.</p>' +
      rows
        .map((x) =>
          line(
            esc(x.kind) + ' · ' + pathText(x.name) + esc(x.status),
            x.size == null ? 'Unknown' : bytes(x.size)
          )
        )
        .join('')
  )
}
async function historyAudit() {
  const path = await pick('file')
  if (!path) return
  const [item] = await call('files', { paths: [path] })
  confirmAction(
    'Inspect this history locally?',
    pathText(path) +
      '<p>Look for common token, password and address patterns. Only totals appear in the report. This check can miss sensitive content.</p>',
    'Review',
    async () => {
      const preview = await call('auditHistory', item)
      panel(
        'Sanitized report',
        '<pre>' + esc(preview) + '</pre>',
        primary('Save these counts…', async () => {
          const folder = await pick()
          if (folder)
            await perform('auditHistory', { ...item, folder, preview }, 'Report saved', (path) =>
              call('reveal', { path })
            )
        })
      )
    }
  )
}

async function explainFile(item) {
  const f = await call('explainFile', { path: item.path, identity: item.identity })
  panel(
    'About this file',
    pathText(f.path) +
      line('Windows owner', esc(f.owner)) +
      line('Likely app or location', esc(f.tool)) +
      line('Modified', esc(new Date(f.modified).toLocaleString())) +
      line('Size', bytes(f.size)) +
      line('On disk', f.allocationKnown ? bytes(f.allocated) : 'Unknown') +
      line('Download cost', esc(f.cost)) +
      '<h3>Evidence</h3>' +
      pathText(f.evidence) +
      '<p>' +
      esc(f.rebuild) +
      '</p>' +
      (f.linked ? '<p>Hard links share storage. Removing this name may release no space.</p>' : '') +
      '<small>This check reads metadata. No file changes were made.</small>',
    btn('Show in Explorer', () => call('reveal', { path: f.path }), 'folder')
  )
}

function reviewUpdates() {
  confirmAction(
    'Check Windows Package Manager?',
    '<p>WinGet will compare installed packages with the winget source. This can contact the source and refresh local catalog data. No updates are installed and no agreements are accepted.</p>',
    'Check available updates',
    () =>
      perform('availableUpdates', {}, null, (report) => {
        panel(
          'Available WinGet updates',
          '<p>Check installed and offered versions below. Apply changes through your package manager, the publisher or Store. This list only covers matches in the winget source.</p><pre class="scroll" style="white-space:pre;max-height:340px">' +
            esc(report) +
            '</pre>',
          handoff('Store updates', 'updates') +
            btn('Check again', reviewUpdates, 'refresh-cw') +
            primary('Done', closeDialog),
          820
        )
      })
  )
}

async function activationPanel(action = 'status', code) {
  const status = await call('activation', { action, code })
  panel(
    'Device activation',
    status.registered
      ? '<p>' +
          (status.active ? 'Activated until ' : 'Expired on ') +
          esc(date(status.until)) +
          '. Release this seat before activating another PC. Your files and recovery tools stay available.</p>'
      : '<p>Activation contacts the publisher with your code and a random installation ID. No filenames or cloud accounts are sent.</p>' +
          field('Activation code', 'activationCode', '', 'password'),
    btn('Done', closeDialog) +
      (status.registered
        ? btn('Refresh', () => activationPanel('renew')) +
          btn('Release seat…', () =>
            confirmAction(
              'Release this PC?',
              '<p>Make this seat available to another device.</p>',
              'Release seat',
              () => activationPanel('release')
            )
          )
        : primary('Activate', () => activationPanel('activate', val('activationCode'))))
  )
}

function packagePanel(rows) {
  const managers = [...new Set(rows.map((x) => x.manager))].sort()
  const all = 'All sources'
  const render = () => {
    const query = val('packageFilter').toLocaleLowerCase(),
      manager = val('packageSource')
    const list = rows.filter(
      (x) => (manager === all || x.manager === manager) && x.name.toLocaleLowerCase().includes(query)
    )
    $('#packageTotal').textContent = list.length + ' of ' + rows.length + ' folders'
    $('#packageList').innerHTML =
      [...Map.groupBy(list, (x) => x.manager)]
        .map(
          ([label, items]) =>
            '<details ' +
            (manager !== all || query ? 'open' : '') +
            '><summary>' +
            esc(label) +
            ' · ' +
            items.length +
            '</summary>' +
            items.map((x) => pathText(x.name)).join('') +
            '</details>'
        )
        .join('') || '<p>No matching folders.</p>'
  }
  panel(
    'Local package folders',
    '<p>Up to 1,000 directories from supported package managers, environments and editor extensions. Only local directory names are read. A folder alone cannot confirm installation. Apply changes through the owning manager.</p>' +
      field('Find package or environment', 'packageFilter', '', 'search') +
      select([all, ...managers], all, render, 'packageSource') +
      '<small id="packageTotal" role="status"></small><div id="packageList"></div>',
    btn('Done', closeDialog)
  )
  $('#packageFilter').oninput = render
  render()
}
