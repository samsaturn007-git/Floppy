let historySort = 'Newest',
  historyGroup = 'None',
  apps,
  appSort = 'Size',
  cloud,
  cloudLoading = false,
  appsLoading = false
function historyPage() {
  const deleted = page === 'Recently Deleted',
    items = state.activity.filter((j) => !deleted || (j.type === 'Recycle' && !j.undone))
  if (deleted) items.push(...state.vaultDeleted)
  const unfinished = deleted
    ? ''
    : state.transfers
        .map(
          (j) =>
            '<section class="card indent stack"><h3>Paused cloud download</h3>' +
            pathText(j.path) +
            pathText(j.tmp) +
            bar((j.offset / (j.size || 1)) * 100, 'var(--green)') +
            line(
              bytes(j.offset) + ' of ' + bytes(j.size),
              btn('Forget', () =>
                confirmAction(
                  'Forget download?',
                  pathText(j.tmp) + '<p>The partial file stays on disk.</p>',
                  'Forget',
                  () => perform('cloud', { method: 'forget', id: j.id })
                )
              ) +
                primary(
                  'Resume',
                  () =>
                    perform('cloud', { method: 'resume', id: j.id }, 'Downloaded', (target) => {
                      render()
                      return call('reveal', { path: target })
                    }),
                  'play'
                )
            ) +
            '</section>'
        )
        .join('')
  if (!items.length && !unfinished)
    return empty(
      deleted ? 'Recently Deleted' : 'Your activity',
      deleted
        ? 'Items sent to the Recycle Bin by Floppy appear here. For vault versions, unlock the original vault.'
        : 'Copies, moves and unfinished transfers will appear here.',
      deleted
        ? btn('View Activity', () => navigate('Activity'), 'history')
        : primary('Copy Files…', chooseCopy, 'copy')
    )
  if (historySort === 'Size') items.sort((a, b) => b.size - a.size)
  else if (historySort === 'Name') items.sort((a, b) => base(a.source).localeCompare(base(b.source)))
  else items.sort((a, b) => b.time - a.time)
  const groupKey = (j) => (historyGroup === 'Action' ? j.type : historyGroup === 'Date' ? date(j.time) : '')
  const groups = Map.groupBy(
    items.filter((j) => !j.pending),
    groupKey
  )
  function receipt(j) {
    if (j.type === 'Vault')
      return (
        '<div class="line receipt" data-find="' +
        esc(j.source.toLowerCase()) +
        '">' +
        line(
          '<b>' +
            esc(j.source) +
            '</b><br><small>' +
            esc(base(j.vaultPath)) +
            ' · ' +
            bytes(j.size) +
            ' · ' +
            date(j.time) +
            '</small>',
          btn(
            'Put Back',
            () => perform('vaultAction', { path: j.vaultPath, ids: [j.id], action: 'restore' }),
            'undo'
          )
        ) +
        '</div>'
      )
    const undo = j.type === 'Organize' && !j.undone,
      put = j.type === 'Recycle' && !j.undone,
      copy = j.target && !j.pending && !['Organize', 'Undo'].includes(j.type) && !j.removed
    return (
      '<div class="line receipt" data-find="' +
      esc([j.type, j.source, j.target, date(j.time)].join(' ').toLowerCase()) +
      '"><div class="row"><div class="grow"><h3 class="clip">' +
      esc(base(j.source)) +
      '</h3><small>' +
      esc(j.type) +
      ' · ' +
      bytes(j.size) +
      ' · ' +
      date(j.time) +
      (j.undone ? ' · Undone' : '') +
      (j.removed ? ' · Removed' : '') +
      '</small></div>' +
      (j.pending
        ? btn('Forget', () =>
            confirmAction(
              'Forget unfinished work?',
              pathText(j.tmp) + '<p>Any staged bytes will stay on disk.</p>',
              'Forget',
              () => perform('forget', j)
            )
          ) + primary('Resume', () => perform('resume', j), 'play')
        : undo
          ? btn('Undo', () => perform('undo', j), 'undo')
          : put
            ? btn('Put Back', () => perform('putBack', j), 'undo')
            : copy
              ? btn(
                  'Restore To…',
                  async () => {
                    const folder = await pick()
                    if (folder)
                      await perform(
                        j.type === 'Archive' ? 'extract' : 'restore',
                        { id: j.id, folder },
                        'Restore verified'
                      )
                  },
                  'download'
                )
              : '') +
      '</div><details><summary class="small">Details</summary>' +
      pathText(j.source) +
      pathText(j.target) +
      pathText(j.hash) +
      '<div class="row wrap">' +
      (j.target ? btn('Show in Explorer', () => call('reveal', { path: j.target }), 'folder') : '') +
      (copy && !j.item
        ? btn('Verify', () => perform('verify', j, 'Verified'), 'check') +
          btn(
            'Make Shortcut…',
            async () => {
              const folder = await pick()
              if (folder) await call('shortcut', { id: j.id, folder })
            },
            'link'
          )
        : '') +
      (j.type === 'Copy' && !j.pending
        ? btn(
            'Recycle Original…',
            () =>
              confirmAction(
                'Recycle the original?',
                pathText(j.source) +
                  '<p>Floppy will test a restore and verify both files first. Sync deletions can propagate.</p>',
                'Recycle',
                () => perform('trash', { id: j.id }),
                true
              ),
            'trash-2'
          )
        : '') +
      '</div></details></div>'
    )
  }
  return (
    '<div class="stack">' +
    hero(page, items.length + ' records', true) +
    unfinished +
    '<div class="row bar">' +
    select(['Newest', 'Size', 'Name'], historySort, (x) => {
      historySort = x
      render()
    }) +
    select(['None', 'Action', 'Date'], historyGroup, (x) => {
      historyGroup = x
      render()
    }) +
    '<input class="grow" id="historySearch" placeholder="Search receipts" type="search"></div><div class="card indent">' +
    items
      .filter((j) => j.pending)
      .map(receipt)
      .join('') +
    [...groups]
      .map(([k, list]) => (k ? '<h2>' + esc(k) + '</h2>' : '') + list.map(receipt).join(''))
      .join('') +
    '</div></div>'
  )
}
document.addEventListener('input', (e) => {
  if (e.target.id === 'historySearch' || e.target.id === 'appSearch')
    for (const el of main.querySelectorAll('[data-find]'))
      el.hidden = !el.dataset.find.includes(e.target.value.toLowerCase())
})
function sharing() {
  return (
    '<div class="stack">' +
    hero('Send or receive files') +
    '<div class="pair">' +
    feature(
      'lock-keyhole',
      'Encrypted file',
      'Send or receive one file up to 4 GiB. Share the key in a separate message.',
      primary('Encrypted Sharing…', shareOptions, 'lock')
    ) +
    feature(
      'share',
      'Readable copy',
      'Choose files to share using File Explorer. Recipients can keep copies.',
      btn(
        'Choose Files…',
        async () => {
          const paths = await pick('file', true)
          if (paths.length)
            panel(
              'Readable copy',
              '<p>In File Explorer, right-click the selected file and choose Share.</p>' +
                paths
                  .map((path) =>
                    line(
                      pathText(path),
                      btn('Show', () => call('reveal', { path }), 'folder')
                    )
                  )
                  .join('')
            )
        },
        'copy',
        'tint'
      )
    ) +
    '</div>' +
    feature(
      'compass',
      'Recover files on another computer',
      'Open a vault in a browser on a trusted computer. Keep the recovery kit separate from the reader.',
      btn('Show Offline Reader', () => call('reader'), 'folder', 'link')
    ) +
    '</div>'
  )
}
function shareOptions() {
  panel(
    'Encrypted Sharing',
    '<p>Keep the key separate from your package. Anyone with both can decrypt the file.</p>' +
      primary('Send an encrypted file…', () => sendShare(), 'lock') +
      btn('Receive a package…', () => receiveShare(), 'download') +
      btn('Direct Cloud…', direct, 'cloud')
  )
}
async function sendShare(account, folderPath) {
  const path = await pick('file')
  if (!path) return
  const folder = await pick()
  if (!folder) return
  const result = await perform('send', { path, folder }, null, () => {})
  const show = (remote = '') =>
    panel(
      'Save your share key',
      pathText(result.target) +
        pathText(remote) +
        '<p>This key is shown once. Save it separately before closing this window.</p><pre>' +
        esc(result.code) +
        '</pre>',
      btn('Show Package', () => call('reveal', { path: result.target }), 'folder') +
        primary('Copy Key', () => call('clipboard', { text: result.code }), 'copy')
    )
  if (account) {
    try {
      const name = await perform(
        'cloud',
        { method: 'upload', id: account.id, dir: folderPath, path: result.target },
        null,
        () => {}
      )
      return show('Verified upload · ' + name)
    } catch (e) {
      show()
      return fail(e)
    }
  }
  show()
}
async function receiveShare(path) {
  if (typeof path !== 'string') path = await pick('file')
  if (!path) return
  panel(
    'Receive encrypted file',
    pathText(path) +
      field('Share key', 'code', '', 'password') +
      '<p>Only open files from senders you trust.</p>',
    primary(
      'Decrypt to Folder…',
      async () => {
        const folder = await pick()
        if (folder)
          await perform('receive', { path, code: val('code'), folder }, 'Decrypted', (target) =>
            call('reveal', { path: target })
          )
      },
      'unlock'
    )
  )
}
function addAccount() {
  const oauth = ['Google Drive', 'Dropbox', 'OneDrive', 'Box']
  function add(provider, x = {}) {
    const count = state.accounts.filter((a) => a.provider === provider).length
    panel(
      'Connect ' + provider,
      field('Account name', 'account', provider + (count ? ' ' + (count + 1) : '')) +
        (['WebDAV', 'Nextcloud', 'S3'].includes(provider)
          ? field(provider === 'S3' ? 'Endpoint (optional)' : 'HTTPS WebDAV URL', 'url') +
            field(provider === 'S3' ? 'Access key' : 'Username', 'user') +
            field(provider === 'S3' ? 'Secret key' : 'App password', 'password', '', 'password')
          : '') +
        (provider === 'S3' ? field('Region', 'region', 'us-east-1') : '') +
        (['S3', 'Google Cloud Storage'].includes(provider) ? field('Bucket', 'bucket') : '') +
        (provider === 'Nextcloud'
          ? '<small>For browser sign-in, enter the server URL and leave username and password blank. For an app password, use the full WebDAV URL.</small>'
          : provider === 'Local folder'
            ? pathText(x.path)
            : oauth.includes(provider) || provider === 'Google Cloud Storage'
              ? '<p>Approve access in your browser.' +
                (provider === 'Box' ? ' Floppy uses its hosted Box token service.' : '') +
                '</p>'
              : ''),
      btn('Back', addAccount) +
        primary(
          'Connect',
          () =>
            perform(
              'cloud',
              {
                method: 'add',
                provider,
                name: val('account'),
                url: val('url'),
                user: val('user'),
                password: $('#password')?.value,
                region: val('region'),
                bucket: val('bucket'),
                ...x,
              },
              'Connected',
              () => {
                cloud = null
                return navigate('Cloud Drive')
              }
            ),
          'plus'
        )
    )
  }
  panel(
    'Add Account',
    oauth.map((provider) => btn('Sign in with ' + provider, () => add(provider), 'cloud')).join('') +
      '<div class="row wrap">' +
      ['Nextcloud', 'WebDAV', 'Local folder', 'S3', 'Google Cloud Storage']
        .map((provider) =>
          btn(provider + '…', async () => {
            if (provider === 'Local folder') {
              const path = await pick()
              if (path) add(provider, { path })
            } else add(provider)
          })
        )
        .join('') +
      '</div><small>S3 and Google Cloud Storage use Direct Cloud. Eject the drive before changing accounts.</small>'
  )
}
async function direct() {
  if (!state.accounts.length) return addAccount()
  panel(
    'Direct Cloud',
    '<p>Choose a folder to upload an encrypted package or download a file. Eject mounted accounts before using Direct Cloud.</p>' +
      state.accounts
        .map((a) =>
          line(
            esc(a.name),
            btn('Browse', () => remoteFolder(a, ''), 'folder')
          )
        )
        .join(''),
    btn('Add Account…', addAccount, 'plus')
  )
}
async function remoteFolder(a, dir) {
  const list = await call('cloud', { method: 'list', id: a.id, dir })
  panel(
    a.name + ' / ' + dir,
    '<small>Downloads use a full remote readback and may cost twice the data. Stop to pause and resume from Activity.</small><div class="row">' +
      btn(
        'Back',
        () => (dir ? remoteFolder(a, dir.split('/').slice(0, -1).join('/')) : direct()),
        'arrow-left'
      ) +
      primary('Send encrypted file…', () => sendShare(a, dir), 'upload') +
      '</div>' +
      list
        .map((x) => {
          const path = [dir, x.Name].filter(Boolean).join('/')
          return line(
            pathText(x.Name),
            x.IsDir
              ? btn('Open', () => remoteFolder(a, path), 'folder')
              : btn(
                  'Receive · ' + bytes(x.Size),
                  async () => {
                    const folder = await pick()
                    if (folder)
                      await perform(
                        'cloud',
                        { method: 'download', id: a.id, path, folder },
                        'Downloaded',
                        (target) =>
                          /\.floppyshare$/i.test(target)
                            ? receiveShare(target)
                            : call('reveal', { path: target })
                      )
                  },
                  'download'
                )
          )
        })
        .join('')
  )
}
async function cloudAction(method, args = {}) {
  await perform('cloud', { method, ...args }, 'Done', () => {
    cloud = null
    render()
  })
}
async function cloudMove(items) {
  const accounts = state.accounts.filter((x) => !x.direct)
  panel(
    'Move to Cloud Drive',
    items.map((x) => pathText(x.path)).join('') +
      '<p>Eject first. Each original goes to the Recycle Bin only after a remote readback and shortcut creation. Mount the drive to use the shortcut.</p>' +
      accounts
        .map((a) =>
          btn(
            a.name,
            () =>
              confirmAction(
                'Move to ' + a.name + '?',
                pathText(items.map((x) => x.path).join('\n')),
                'Upload and recycle',
                () =>
                  perform('cloudMove', { id: a.id, items }, 'Moved', () => scanFolder(currentData().root)),
                true
              ),
            'cloud-upload'
          )
        )
        .join(''),
    btn('Add Account…', addAccount, 'plus')
  )
}
function cloudPage() {
  if (!cloud && !cloudLoading) {
    cloudLoading = true
    call('cloud', { method: 'status' })
      .then((s) => {
        cloud = s
        if (page === 'Cloud Drive') render()
      })
      .finally(() => (cloudLoading = false))
  }
  const a = state.accounts,
    m = cloud?.letter,
    s = state.settings
  const offline = state.activity.filter((j) => j.type === 'Offline' && !j.pending && !j.removed)
  const add = primary('Add Account…', addAccount, 'plus', !!m)
  const intro =
    '<section class="card indent"><div class="row">' +
    badge('hard-drive') +
    '<div><h2>Connect a cloud account</h2><p>Open files on demand without syncing an entire drive. Floppy uploads changes as you save.</p></div></div><div class="stack line" style="align-items:start"><span>' +
    icon('cloud') +
    ' &nbsp; Google Drive, Dropbox, OneDrive and Box</span><span>' +
    icon('server') +
    ' &nbsp; Nextcloud, WebDAV and local sync folders</span>' +
    add +
    '</div></section>'
  const capacity = (k, v) =>
    select(['1', '2', '4', '8', '16', '32', '64', '128'], String(v || 8), (n) => setting(k, +n))
  return (
    '<div class="stack">' +
    hero(m ? 'Floppy (' + m + ')' : 'Your files in Explorer', '', !!a.length) +
    (!a.length
      ? intro
      : '<section class="card indent"><div class="row wrap">' +
        (m
          ? primary('Open in Explorer', () => call('folder', { path: m + '\\' }), 'folder') +
            btn('Refresh Drive', () => cloudAction('refresh'), 'refresh-cw') +
            btn('Eject', () => cloudAction('eject'), 'eject')
          : primary(
              'Mount in Explorer',
              () => cloudAction('connect'),
              'hard-drive',
              !a.some((x) => !x.direct)
            ) + btn('Get WinFsp ↗', () => call('winfsp'), 'download')) +
        btn('Direct Cloud…', direct, 'cloud') +
        '</div><p>' +
        (m
          ? (cloud.pending || 0) +
            ' pending · ' +
            (cloud.uploading || 0) +
            ' uploading · ' +
            (cloud.retrying || 0) +
            ' retrying'
          : 'WinFsp is required for mounting. Changes sync both ways, including deletions.') +
        '</p><div class="row spaced"><h2>Accounts</h2>' +
        add +
        '</div>' +
        a
          .map((x) =>
            line(
              '<b>' +
                esc(x.name) +
                '</b> · ' +
                esc(x.provider) +
                '<br><small>' +
                (cloud?.space?.[x.id]?.free != null
                  ? bytes(cloud.space[x.id].free) + ' free'
                  : x.direct
                    ? 'Direct Cloud'
                    : '') +
                '</small>',
              m && !x.direct
                ? btn('Open', () => call('folder', { path: m + '\\' + x.name }), 'folder')
                : btn('Browse', () => remoteFolder(x, ''), 'folder') +
                    btn(
                      'Disconnect',
                      () =>
                        confirmAction('Disconnect account?', pathText(x.name), 'Disconnect', () =>
                          cloudAction('remove', x)
                        ),
                      '',
                      '',
                      !!m
                    )
            )
          )
          .join('') +
        '</section>' +
        '<section class="card indent stack">' +
        toggle('Mount at launch and resume uploads', s.mount, (v) => setting('mount', v)) +
        toggle('Launch at login', s.login, (v) => setting('login', v)) +
        '<div class="row">Drive letter ' +
        (m ? m : select('DEFGHIJKLMNOPQRSTUVWXYZ'.split(''), s.letter || 'F', (v) => setting('letter', v))) +
        '</div>' +
        (m
          ? '<div class="row">' +
            btn(
              'Play Movie…',
              async () => {
                const path = await pick('file', false, null, m + '\\')
                if (path) await preview({ ...(await call('files', { paths: [path] }))[0], kind: 'Video' })
              },
              'play'
            ) +
            btn('Edit Movie…', () => editMovie(m), 'scissors') +
            btn('Search Files', () => searchCloud(m), 'search') +
            '</div>'
          : '') +
        '</section>') +
    (a.length || offline.length
      ? '<section class="card indent"><h2>Local cache</h2>' +
        line(
          bytes(cloud?.bytes) + ' cached · Limit in GiB',
          m ? String(s.cache || 8) : capacity('cache', s.cache)
        ) +
        (!m
          ? toggle('Stream reads without retaining a disk copy', s.stream, (v) => setting('stream', v))
          : '') +
        (cloud?.items || [])
          .map((x) =>
            line(
              pathText((x.dirty ? 'Unsent · ' : '') + x.name),
              btn('Preview', () => preview({ ...x, name: base(x.path) })) +
                btn('Save As…', () => reviewCopy([x]))
            )
          )
          .join('') +
        '</section><section class="card indent"><h2>Offline copies</h2><p>Read-only snapshots remain available after ejecting.</p>' +
        line(
          'Limit in GiB',
          capacity('budget', s.budget) +
            primary(
              'Keep Offline…',
              async () => {
                const paths = await pick('file', true)
                if (paths.length) await perform('offline', { paths }, 'Saved offline')
              },
              'pin'
            )
        ) +
        offline
          .map((j) =>
            line(
              pathText(base(j.source)) + '<small>' + bytes(j.size) + '</small>',
              btn('Show', () => call('reveal', { path: j.target })) +
                btn('Remove', () =>
                  confirmAction(
                    'Remove this snapshot?',
                    pathText(j.target),
                    'Remove',
                    () => perform('removeOffline', j),
                    true
                  )
                )
            )
          )
          .join('') +
        '</section>'
      : '') +
    '</div>'
  )
}
async function searchCloud(m) {
  const data = await call('scan', { path: m + '\\', drive: true })
  panel('Cloud filenames', '<input id="findCloud" placeholder="Search"><div id="cloudMatches"></div>')
  $('#findCloud').oninput = () => {
    $('#cloudMatches').innerHTML = data.items
      .filter((x) => matchText(x, val('findCloud')))
      .slice(0, 100)
      .map((x) =>
        line(
          pathText(x.path),
          btn('Show', () => call('reveal', x))
        )
      )
      .join('')
    sweep()
  }
}
function automations() {
  const add = async (mode) => {
    const path = mode === 'Watch Downloads' ? sys.downloads : await pick()
    if (!path) return
    const rule = mode === 'New Rule'
    panel(
      mode,
      pathText(path) +
        (rule
          ? field('Rule name', 'rule', 'Organize files') +
            field('Name contains', 'contains') +
            field('Extension', 'ext') +
            field('Minimum MB', 'min', '0', 'number') +
            field('Destination subfolder', 'folder', 'Organized') +
            '<label><input id="future" type="checkbox">Only new files</label><label><input id="auto" type="checkbox">Automatically move matching files</label>'
          : '') +
        '<p>Runs while Floppy is open. Files must be unchanged across two checks about one minute apart.' +
        (mode === 'Watch Downloads' ? ' Existing downloads are ignored.' : '') +
        '</p>',
      primary(
        'Save',
        () => {
          if (rule && !val('folder')) throw Error('Choose a subfolder.')
          return perform(
            'addJob',
            {
              mode,
              path,
              name: val('rule') || mode,
              ext: val('ext'),
              contains: val('contains'),
              min: +val('min') || 0,
              folder: val('folder'),
              auto: !!$('#auto')?.checked,
              future: !!$('#future')?.checked,
            },
            'Automation saved'
          )
        },
        'check'
      )
    )
  }
  const buttons =
    primary('Watch Downloads…', () => add('Watch Downloads'), 'download') +
    btn('New Rule…', () => add('New Rule'), 'plus') +
    btn('Pin Folder…', () => add('Pin Folder'), 'pin')
  if (!state.jobs.length)
    return empty(
      'Automate a folder',
      'Watch Downloads for name and folder suggestions, create a rule or keep a folder offline.',
      buttons
    )
  return (
    '<div class="stack">' +
    hero('Automate a folder', '', true) +
    '<div class="row wrap">' +
    buttons +
    '</div>' +
    state.jobs
      .map(
        (j) =>
          '<section class="card indent stack"><h2>' +
          esc(j.name) +
          '</h2>' +
          pathText(j.path) +
          '<small>' +
          esc(j.error || (j.paused ? 'Paused' : j.auto ? 'Automatic moves enabled' : j.mode)) +
          ' · ' +
          j.candidates.length +
          ' pending</small><div class="row wrap">' +
          btn(
            'Preview Matches',
            async () => {
              const files = await call('tick', { id: j.id, preview: true })
              panel('Matches', files.map((x) => pathText(x.path)).join('') || 'No matches')
            },
            'eye'
          ) +
          (j.candidates.length
            ? primary('Review', () => organizePanel(j.candidates, j.folder, j), 'list-checks') +
              btn('Skip', () => perform('editJob', { id: j.id, clear: true }))
            : '') +
          btn(j.paused ? 'Resume' : 'Pause', () => perform('editJob', { id: j.id })) +
          btn('Remove', () => perform('editJob', { id: j.id, remove: true }), 'trash-2') +
          '</div></section>'
      )
      .join('') +
    '</div>'
  )
}
function agents() {
  async function grant() {
    const path = await pick()
    if (!path) return
    async function plugin(portable) {
      const folder = $('#destination').checked ? await pick() : null
      const output = await pick()
      if (!output) return
      await perform(
        'plugin',
        { path, folder, names: $('#names').checked, output, portable },
        'Exported desktop plugin'
      )
    }
    panel(
      'New Client',
      pathText(path) +
        '<p>Metadata access expires after 15 minutes. Clients can forward this information. All changes require your approval.</p><label><input id="names" type="checkbox">Include filenames</label><label><input id="destination" type="checkbox">Choose a copy destination</label><small>Desktop plugins ask you to approve each session. The export contains no grant token.</small>',
      btn('Save Local Plugin…', () => plugin(false)) +
        btn('Save Portable ZIP…', () => plugin(true)) +
        primary('Create MCP Configuration', async () => {
          const folder = $('#destination').checked ? await pick() : null
          const text = await call('grant', { path, folder, names: $('#names').checked })
          await refresh()
          render()
          panel(
            'Local MCP configuration',
            '<p>Store this token privately. Revoke access if exposed.</p><pre>' + esc(text) + '</pre>',
            primary('Copy', () => call('clipboard', { text }), 'copy')
          )
        })
    )
  }
  const add = primary('New Client…', grant, 'plus')
  const grants = state.grants.filter((x) => x.expires > Date.now())
  if (!grants.length)
    return empty(
      'Agent access is off',
      'Connect a local MCP client to one folder. Review each proposal before Floppy copies, organizes or recycles a file.',
      add
    )
  return (
    '<div class="stack">' +
    hero('Local agent access', '', true) +
    '<div class="row">' +
    add +
    btn('Refresh', () => navigate('Agents'), 'refresh-cw') +
    '</div><section class="card indent">' +
    grants
      .map((g) =>
        line(
          pathText(g.path) +
            (g.id === 'desktop'
              ? '<small>Desktop plugin · asks each session</small>'
              : '<small>Expires ' + new Date(g.expires).toLocaleTimeString() + '</small>'),
          btn('Revoke', () => perform('revoke', g))
        )
      )
      .join('') +
    '</section><h2>Requests</h2>' +
    state.requests
      .filter((r) => grants.some((g) => g.id === r.grant && g.session === r.session))
      .map(
        (r) =>
          '<div class="card indent">' +
          line(
            '<b>' + esc(r.action) + '</b>' + pathText(r.path),
            r.status || r.expires < Date.now()
              ? esc(r.status || 'Expired')
              : btn('Decline', () => perform('approve', { id: r.id, reject: true })) +
                  primary('Review', () =>
                    panel(
                      r.action,
                      pathText(r.path) +
                        (r.action === 'propose_organization'
                          ? field('Subfolder', 'sub', 'Organized')
                          : r.action === 'propose_offload'
                            ? pathText(r.folder)
                            : ''),
                      primary('Approve once', () => perform('approve', { id: r.id, folder: val('sub') }))
                    )
                  )
          ) +
          '</div>'
      )
      .join('') +
    '</div>'
  )
}
function applications() {
  if (!apps && !appsLoading) {
    appsLoading = true
    call('apps')
      .then((x) => {
        apps = x
        if (page === 'Applications') render()
      })
      .catch(fail)
      .finally(() => (appsLoading = false))
  }
  return (
    '<div class="stack">' +
    hero('Applications', (apps?.length || 0) + ' installed applications', true) +
    '<div class="row bar">' +
    select(['Size', 'Name', 'Running'], appSort, (x) => {
      appSort = x
      render()
    }) +
    '<input id="appSearch" class="grow" type="search" placeholder="Find an app">' +
    btn(
      'Refresh',
      () => {
        apps = null
        render()
      },
      'refresh-cw'
    ) +
    btn('Uninstall & Review', () => call('uninstall'), 'trash-2') +
    '</div><div class="card indent">' +
    (apps || [])
      .sort((a, b) =>
        appSort === 'Size'
          ? b.size - a.size
          : appSort === 'Running'
            ? Number(b.running) - Number(a.running)
            : a.name.localeCompare(b.name)
      )
      .map(
        (x) =>
          '<div class="line" data-find="' +
          esc((x.name + ' ' + x.publisher).toLowerCase()) +
          '">' +
          line(
            '<h3>' +
              esc(x.name) +
              '</h3><small>' +
              esc(x.publisher) +
              ' · ' +
              esc(x.version) +
              (x.running ? ' · Running' : '') +
              '</small>',
            bytes(x.size) +
              btn('Review', () =>
                panel(
                  x.name,
                  pathText(x.path) +
                    '<p>Sizes are reported by Windows installers. An archive contains this folder only. Restoring an installed application may require the original installer.</p>',
                  btn('Show Folder', () => call('folder', x), 'folder', '', !x.path) +
                    btn('Uninstall…', () => call('uninstall')) +
                    primary(
                      'Archive Copy…',
                      async () => {
                        const folder = await pick()
                        if (folder) await perform('archive', { path: x.path, folder }, 'Archive verified')
                      },
                      'archive',
                      !x.path || x.running
                    )
                )
              )
          ) +
          '</div>'
      )
      .join('') +
    '</div></div>'
  )
}
function settingsPage() {
  const s = state.settings
  const t = (label, k, def = false) =>
    toggle(label, s[k] ?? def, async (v) => {
      await setting(k, v)
      if (!v && k === 'scan') await setting('last', null)
    })
  return (
    '<div class="stack">' +
    hero('Settings', '', true) +
    '<section class="card indent stack"><h2>Desktop</h2>' +
    line(
      'Appearance',
      select(
        ['System', 'Light Mode', 'Dark Mode'],
        { light: 'Light Mode', dark: 'Dark Mode' }[s.theme] || 'System',
        (v) => setting('theme', v.split(' ')[0].toLowerCase())
      )
    ) +
    t('Show Floppy in the system tray and keep running when closed', 'tray', true) +
    t('Show a drop tray at the top edge of the screen', 'edge') +
    t('Launch at login', 'login') +
    t('Add Organize with Floppy to Explorer’s Send to menu', 'sendTo') +
    '</section><section class="card indent stack"><h2>Files</h2>' +
    t('Measure disk usage at launch', 'measure', true) +
    t('Scan a local folder at launch', 'scan', true) +
    t('Auto-rescan while organizing', 'auto') +
    line(
      'Cloud bandwidth limit · MiB/s',
      select(['Unlimited', '1', '2', '5', '10', '20', '50', '100'], String(s.speed || 'Unlimited'), (v) =>
        setting('speed', +v || 0)
      )
    ) +
    t('Pause new cloud transfers on metered networks', 'metered') +
    '</section><section class="card indent stack"><h2>Privacy & recovery</h2><small>Activity stores paths, file hashes and job metadata locally. Vault keys stay in memory until you lock the vault or quit.</small>' +
    line(
      'Vault preview limit · MiB',
      select(['1', '4', '8', '16', '32'], String(s.preview || 8), (v) => setting('preview', +v))
    ) +
    line(
      'Local diagnostics',
      btn(
        'Preview',
        () =>
          panel(
            'Diagnostics',
            '<pre>' +
              esc(
                JSON.stringify(
                  {
                    version: sys.version,
                    os: sys.os,
                    accounts: state.accounts.length,
                    jobs: state.jobs.length,
                    receipts: state.activity.length,
                    skipped: measurement?.skipped,
                  },
                  null,
                  2
                )
              ) +
              '</pre>'
          ),
        'info'
      )
    ) +
    btn('Show Offline Reader', () => call('reader'), 'folder') +
    '</section><div class="row spaced"><small>Floppy for Windows · ' +
    esc(sys.version) +
    '</small>' +
    btn('Quit Floppy', () => call('quit'), 'power') +
    '</div></div>'
  )
}
function help() {
  panel(
    'Floppy for Windows',
    '<p>Scan files, verify a copy and restore it to a separate folder before removing anything. Keep independent backups. For cloud mounting install WinFsp and wait for uploads before ejecting.</p>' +
      Object.entries({
        'Scan Folder': 'Ctrl O',
        'Copy Files': 'Ctrl U',
        'Connect a Drive': 'Ctrl K',
        'Restore Files': 'Ctrl Shift R',
        Find: 'Ctrl F',
        Preview: 'Space',
        'Undo latest move or recycling': 'Ctrl Alt Z',
      })
        .map(([label, key]) => line(label, key))
        .join(''),
    btn('Settings', () => navigate('Settings'), 'settings')
  )
}
document.addEventListener('keydown', async (e) => {
  if (modal.open) return
  const key = e.key.toLowerCase()
  if (e.ctrlKey || e.metaKey) {
    const handlers = {
      o: chooseScan,
      u: chooseCopy,
      k: connect,
      r: () => e.shiftKey && restoreFiles(),
      f: () => {
        const input = $('input[type=search]')
        if (input) {
          input.hidden = false
          input.focus()
        }
      },
      a: () => {
        if ($('#rows') && e.target.tagName !== 'INPUT') {
          selected = new Set(visible)
          filterRows()
        }
      },
      '[': () => {
        if (stack.length) {
          stack.pop()
          render()
        }
      },
      z: () => {
        const j = state.activity
          .filter((j) => !j.pending && !j.undone && ['Recycle', 'Organize'].includes(j.type))
          .sort((a, b) => b.time - a.time)[0]
        if (e.altKey && j)
          confirmAction(
            j.type === 'Recycle' ? 'Put back latest file?' : 'Undo latest move?',
            pathText(j.source),
            'Undo',
            () => perform(j.type === 'Recycle' ? 'putBack' : 'undo', j)
          )
      },
    }
    if ((key === 'z' && !e.altKey) || (key === 'r' && !e.shiftKey)) return
    if (Object.hasOwn(handlers, key) && !(key === 'a' && e.target.tagName === 'INPUT')) {
      e.preventDefault()
      await handlers[key]()
    }
  } else if (key === ' ' && $('#rows') && e.target.tagName !== 'INPUT' && selected.size) {
    e.preventDefault()
    await preview([...selected][0])
  }
})
document.addEventListener('dragover', (e) => {
  e.preventDefault()
  if (!modal.open) $('#drop').hidden = false
})
document.addEventListener('dragleave', (e) => {
  if (!e.relatedTarget) $('#drop').hidden = true
})
document.addEventListener('drop', async (e) => {
  e.preventDefault()
  $('#drop').hidden = true
  const paths = api.drop([...e.dataTransfer.files])
  if (paths.length && !modal.open) reviewCopy(await call('files', { paths }))
})
async function start() {
  await refresh()
  sys = await call('system')
  render()
  explorerSelection().catch(fail)
  if (state.settings.measure !== false) measure().catch(fail)
  if (state.settings.scan !== false) scanFolder(state.settings.last || sys.downloads).catch(fail)
  setInterval(async () => {
    if (modal.open || busy) return
    if (page === 'Cloud Drive' && cloud?.letter) {
      cloud = await call('cloud', { method: 'status' })
      render()
    }
    if (page === 'Agents') {
      await refresh()
      render()
    }
  }, 5000)
  setInterval(() => {
    if (page === 'Organize' && state.settings.auto && scanData && !selected.size && !modal.open && !busy)
      scanFolder(scanData.root)
  }, 60000)
}
start().catch(fail)
