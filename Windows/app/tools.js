let historySort = 'Newest',
  historyGroup = 'None',
  apps,
  appSort = 'Size',
  cloud,
  cloudLoading = false,
  appsLoading = false
function recheckUpload(j) {
  confirmAction(
    'Recheck cloud copy?',
    pathText(j.remote) +
      '<p>Read ' +
      bytes(j.size) +
      ' from the provider to check the saved revision and digest. This leaves both locations unchanged. It does not compare later edits to the local file.</p>',
    'Read and verify',
    () => perform('cloud', { method: 'recheck', id: j.id }, 'Remote version and digest verified')
  )
}
function placementRows() {
  return (state.placements || [])
    .map((b) => {
      const remaining = b.files.filter((x) => !x.started && !x.next)
      const title =
        (b.finished ? 'Completed' : 'Review') +
        ' · ' +
        (b.move ? 'Move' : 'Copy') +
        ' · ' +
        b.files.length +
        ' files'
      const detail = () =>
        panel(
          title,
          pathText(b.folder || b.name) +
            b.files.map((x) => line(pathText(x.path) + pathText('→ ' + x.to), esc(x.state))).join('') +
            '<p>Only files that never started can enter a new copy plan. Resume outstanding transfers separately. Check both locations before retrying an interrupted move.</p>',
          btn('Close', closeDialog) +
            btn('Dismiss summary', () =>
              confirmAction(
                'Dismiss this batch?',
                '<p>Individual receipts, files and queued transfers stay in place.</p>',
                'Dismiss',
                () => perform('dismissBatch', { id: b.id })
              )
            ) +
            (remaining.length
              ? primary('Review ' + remaining.length + ' unstarted as copies…', async () => {
                  const r = await call('remaining', { id: b.id })
                  return planReview(r.items, r.id, false, r.volume, r.folder, r.outputs, r.previous)
                })
              : ''),
          700
        )
      return line(
        '<b>' +
          esc(title) +
          '</b>' +
          pathText(b.folder || b.name) +
          '<small>' +
          esc(new Date(b.time).toLocaleString()) +
          ' · ' +
          remaining.length +
          ' unstarted</small>',
        btn('Batch details…', detail)
      )
    })
    .join('')
}
function historyPage() {
  const deleted = page === 'Recently Deleted',
    cutoff = historyPeriod === 'All time' ? 0 : Date.now() - parseInt(historyPeriod) * 864e5,
    items = state.activity.filter((j) =>
      deleted ? j.type === 'Recycle' && !j.undone : j.pending || !cutoff || j.time >= cutoff
    )
  if (deleted) items.push(...state.vaultDeleted)
  const unfinished = deleted
    ? ''
    : placementRows() +
      uploadRows() +
      state.transfers
        .map(
          (j) =>
            '<section class="card indent stack"><h3>' +
            (j.verified ? 'Verified download ready' : 'Paused cloud download') +
            '</h3>' +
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
                (j.verified
                  ? btn(
                      'Save a copy…',
                      async () => {
                        const folder = await pick()
                        if (folder)
                          await perform(
                            'saveDownload',
                            { id: j.id, folder },
                            'Saved and verified. The transfer is still queued.',
                            (result) => call('reveal', { path: result.target })
                          )
                      },
                      'save'
                    )
                  : '') +
                primary(
                  j.verified ? 'Finish offline' : 'Resume',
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
  if (!items.length && !unfinished && (deleted || !state.activity.length))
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
      put = j.type === 'Recycle' && !j.undone && j.recoverable === true,
      copy =
        j.target &&
        !j.pending &&
        !['Organize', 'Undo', 'Startup disabled', 'Startup restored'].includes(j.type) &&
        !j.removed
    return (
      '<div class="line receipt" data-find="' +
      esc([j.type, j.source, j.target, date(j.time)].join(' ').toLowerCase()) +
      '"><div class="row"><div class="grow"><h3 class="clip">' +
      esc(base(j.source)) +
      '</h3><small>' +
      esc(j.type) +
      (j.type === 'Recycle' && !j.recoverable ? ' · Check Recycle Bin manually' : '') +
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
      pathText(j.remote) +
      (j.shortcut
        ? pathText(j.shortcut) + (j.companions || []).map((x) => pathText(x.shortcut)).join('')
        : '') +
      (j.shortcut &&
      !j.nativeFile &&
      j.grant &&
      !j.undone &&
      j.cloudTarget?.[0] !== (state.settings.letter || 'F')
        ? btn('Add shortcut for new drive…', () =>
            confirmAction(
              'Verify and add a shortcut?',
              pathText(j.remote) +
                '<p>Mount the new letter first. Floppy reads ' +
                bytes(j.size) +
                ' through the drive, checks the receipt and creates a separate shortcut next to the old one.</p>',
              'Check and create',
              () =>
                perform('route', { action: 'companion', id: j.id }, 'Shortcut created', async (path) => {
                  render()
                  await call('reveal', { path })
                })
            )
          )
        : '') +
      (j.type === 'Recycle' && !j.recoverable && !j.undone
        ? btn('Check Recycle Bin', () => perform('recheckBin', { id: j.id }, 'Matching entry found'))
        : '') +
      (j.type === 'Verified upload' && j.grant && j.version
        ? btn('Recheck cloud copy…', () => recheckUpload(j)) +
          (j.rechecked ? '<small>Verified ' + esc(new Date(j.rechecked).toLocaleString()) + '</small>' : '')
        : '') +
      (j.remote && j.grant && j.version && ['Recycle', 'Verified upload'].includes(j.type)
        ? btn(j.nativeFile ? 'Verify and reveal…' : 'Reopen on drive…', () =>
            confirmAction(
              j.nativeFile ? 'Verify the cloud copy?' : 'Verify the mounted file?',
              pathText(j.remote) +
                (j.nativeFile
                  ? '<p>Connect the original Cloud Files folder or mount WinFsp. Floppy will read '
                  : '<p>Mount the original account first. Floppy will read ') +
                bytes(j.size) +
                ' from the drive, compare all bytes to the receipt and show the verified file in Explorer. This can populate the local cache.</p>',
              'Read and reveal',
              () =>
                perform('route', { action: 'reopen', id: j.id }, 'Drive copy verified', async (path) => {
                  render()
                  await call('reveal', { path })
                })
            )
          )
        : '') +
      (j.remote && j.account
        ? btn('Restore cloud copy…', async () => {
            const folder = await pick()
            if (folder)
              await perform(
                'cloud',
                { method: 'download', id: j.account, path: j.remote, folder, receipt: j.id },
                'Downloaded and verified'
              )
          })
        : '') +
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
    (!deleted ? activitySummary(items) : '') +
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
      btn(
        'Export activity receipts…',
        async () => {
          const folder = await pick()
          if (folder)
            confirmAction(
              'Export activity history?',
              pathText(folder) +
                '<p>Includes local paths, remote names, checksums and recovery status. Store the JSON privately.</p>',
              'Export',
              () =>
                perform('exportReceipts', { folder }, 'Export verified', (path) => call('reveal', { path }))
            )
        },
        'download'
      ) + btn('Show Offline Reader', () => call('reader'), 'folder', 'link')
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
function signInProgress(status) {
  if (status === 'ended') {
    if ($('#browserWaiting')) closeDialog()
    return
  }
  if (!busy) return
  panel(
    'Finish signing in',
    '<p id="browserWaiting">Review access in your browser, then return to Floppy. ' +
      (status === 'reopen'
        ? 'The browser could not open automatically.'
        : 'If you closed the tab, reopen it below.') +
      '</p>',
    btn('Cancel', () => call('cancelSignIn')) +
      primary('Reopen Browser', () => call('reopenBrowser'), 'external-link')
  )
}
function addAccount(renew) {
  const oauth = ['Google Drive', 'Dropbox', 'OneDrive', 'Box', 'pCloud']
  function add(provider, x = {}) {
    const count = state.accounts.filter((a) => a.provider === provider).length
    panel(
      'Connect ' + provider,
      (renew?.id
        ? pathText(renew.name) +
          '<p>Sign in to the same account. Floppy checks its identity before replacing credentials. Open Activity to resume held transfers.</p>'
        : field('Account name', 'account', provider + (count ? ' ' + (count + 1) : ''))) +
        (['WebDAV', 'Nextcloud', 'S3'].includes(provider)
          ? field(provider === 'S3' ? 'Endpoint (optional)' : 'HTTPS WebDAV URL', 'url') +
            field(provider === 'S3' ? 'Access key' : 'Username', 'user') +
            field(provider === 'S3' ? 'Secret key' : 'App password', 'password', '', 'password')
          : '') +
        (provider === 'Drime'
          ? '<p>For browser sign-in use a registered public Drime desktop client. For your own storage you can instead enter a personal API token. Never enter your account password.</p>' +
            field('Public desktop client ID', 'drimeClient', renew?.clientId || '') +
            field('Or personal API token', 'password', '', 'password') +
            field('Workspace ID · blank for personal storage', 'drimeWorkspace', renew?.workspace || '') +
            '<small>Workspace connections stay out of personal placement. Use a token with access to files, folders and storage usage.</small>'
          : '') +
        (provider === 'S3' ? field('Region', 'region', 'us-east-1') : '') +
        (['S3', 'Google Cloud Storage'].includes(provider) ? field('Bucket', 'bucket') : '') +
        (provider === 'Nextcloud'
          ? '<small>For browser sign-in, enter the server URL and leave username and password blank. For an app password, use the full WebDAV URL.</small>'
          : provider === 'Local folder'
            ? pathText(x.path)
            : oauth.includes(provider) || provider === 'Google Cloud Storage'
              ? '<p>Approve access in your browser.' +
                (provider === 'Box'
                  ? ' Floppy uses its hosted Box token service.'
                  : provider === 'Google Drive'
                    ? ' Google Drive requires full Drive access. Edits and deletions in the mounted drive can sync to Google.'
                    : '') +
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
                clientId: val('drimeClient'),
                workspace: val('drimeWorkspace'),
                region: val('region'),
                bucket: val('bucket'),
                ...x,
              },
              'Connected',
              () => {
                cloud = null
                cloudTab = 0
                return navigate('Cloud Drive')
              }
            ),
          'plus'
        )
    )
  }
  if (renew?.id) return add(renew.provider, { renew: renew.id })
  panel(
    'Add Account',
    oauth.map((provider) => btn('Sign in with ' + provider, () => add(provider), 'cloud')).join('') +
      '<div class="row wrap">' +
      ['Nextcloud', 'WebDAV', 'Local folder', 'S3', 'Google Cloud Storage', 'Drime']
        .map((provider) =>
          btn(provider + '…', async () => {
            if (provider === 'Local folder') {
              const path = await pick()
              if (path) add(provider, { path })
            } else add(provider)
          })
        )
        .join('') +
      '</div><small>S3 and Google Cloud Storage use Direct Cloud. A clean drive pauses during connection changes.</small>'
  )
}
async function direct() {
  if (!state.accounts.length) return addAccount()
  panel(
    'Direct Cloud',
    '<p>Choose a folder to upload an encrypted package or download a file. Floppy pauses a clean Explorer drive for direct operations, then reconnects it. Close open files first.</p>' +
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
async function searchNames(query = '', id = '', offset = 0) {
  const s = await call('cloud', { method: 'searchNames', query, id, offset })
  const account = (f) => state.accounts.find((a) => a.id === f.account)
  const title = (f) => (account(f)?.label || account(f)?.name || 'Unavailable') + ' / ' + f.dir
  const age = (f) => 'Saved ' + new Date(f.time).toLocaleString()
  function refreshFolder(f) {
    const a = account(f)
    return btn('Check folder…', () => remoteFolder(a, f.dir), 'refresh-cw', '', !a)
  }
  panel(
    'Search saved names',
    '<p>Local snapshots expire after seven days. A clean drive pauses for live checks. A result may have moved or changed.</p>' +
      field('File or folder name', 'cloudQuery', query) +
      '<div class="row wrap">' +
      btn('All accounts', () => searchNames(val('cloudQuery')), '', !id ? 'primary' : '') +
      state.accounts
        .filter((x) => s.folders.some((f) => f.account === x.id))
        .map((a) =>
          btn(a.label || a.name, () => searchNames(val('cloudQuery'), a.id), '', id === a.id ? 'primary' : '')
        )
        .join('') +
      '</div>' +
      (query.trim()
        ? '<h3>' +
          s.count +
          ' matches</h3>' +
          s.results
            .map((hit) => {
              const f = s.folders.find((x) => x.id === hit.folder)
              return line(
                pathText(hit.name) + pathText(title(f)) + '<small>' + esc(age(f)) + '</small>',
                refreshFolder(f)
              )
            })
            .join('') +
          (offset ? btn('Previous', () => searchNames(query, id, offset - 60)) : '') +
          (offset + 60 < s.count ? btn('Next', () => searchNames(query, id, offset + 60)) : '')
        : '') +
      '<h3>Saved folders</h3>' +
      (s.folders
        .filter((f) => !id || f.account === id)
        .map((f) =>
          line(
            pathText(title(f)) + '<small>' + esc(age(f)) + ' · ' + f.count + ' names</small>',
            refreshFolder(f) +
              btn('Forget', async () => {
                await call('cloud', { method: 'forgetNames', id: f.id })
                return searchNames()
              })
          )
        )
        .join('') || '<p>Open Browse on an account and choose Save names for search.</p>'),
    btn('Done', closeDialog) + primary('Search', () => searchNames(val('cloudQuery'), id), 'search'),
    700
  )
  $('#cloudQuery').addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      e.preventDefault()
      searchNames(val('cloudQuery'), id).catch(fail)
    }
  })
}
function nativeFor(id) {
  return (
    cloud?.nativeRoots?.find((x) => x.account === id) ||
    (cloud?.native?.enabled && (!cloud.native.account || cloud.native.account === id) ? cloud.native : null)
  )
}
async function remoteFolder(a, dir, cursor, history = [], load = call) {
  const { rows: list, next } = await load('cloud', { method: 'page', id: a.id, dir, cursor })
  const offset = history.length * 100
  panel(
    a.name + ' / ' + dir,
    '<small>Downloads use a full remote readback and may cost twice the data. Stop to pause and resume from Activity.</small><div class="row wrap">' +
      btn(
        'Back',
        () => (dir ? remoteFolder(a, dir.split('/').slice(0, -1).join('/')) : direct()),
        'arrow-left'
      ) +
      btn('Refresh folder', () => remoteFolder(a, dir, undefined, [], load), 'refresh-cw') +
      (a.recoveryOnly
        ? '<small>Recovery only</small>'
        : primary('Send encrypted file…', () => sendShare(a, dir), 'upload')) +
      btn(
        'Review usage',
        async () => remoteUsage(a, dir, await call('cloud', { method: 'list', id: a.id, dir })),
        'chart-pie'
      ) +
      (nativeFor(a.id)?.enabled
        ? btn(
            'Link this folder…',
            () =>
              confirmAction(
                'Link this folder and subfolders?',
                pathText(dir || a.name) +
                  '<p>Floppy will check this account every 15 minutes and create placeholders for supported files. New remote versions appear separately. Deletions never propagate. Empty folders and unsupported files are skipped. Allow the scan to finish before switching drives.</p>',
                'Link folder',
                () => nativeAction(a, 'link', { path: dir })
              ),
            'folder-sync'
          )
        : '') +
      (!a.path && !a.recoveryOnly && a.grant
        ? btn('Save names for search…', () =>
            confirmAction(
              'Save names on this PC?',
              pathText(a.name + ' / ' + dir) +
                '<p>Recheck this folder and keep only its immediate names and folder path locally for seven days. No file contents or subfolder scans. Refresh replaces the previous snapshot. Forget it in Search saved names.</p>',
              'Save names',
              () =>
                perform('cloud', { method: 'indexNames', id: a.id, grant: a.grant, dir }, 'Names saved', () =>
                  searchNames('', a.id)
                )
            )
          )
        : '') +
      '</div>' +
      (next || offset
        ? line(
            offset + 1 + '–' + (offset + list.length),
            btn(
              'Previous',
              () => remoteFolder(a, dir, history.at(-1), history.slice(0, -1), load),
              '',
              '',
              offset === 0
            ) + btn('Next', () => remoteFolder(a, dir, next, [...history, cursor], load), '', '', !next)
          )
        : '') +
      list
        .map((x) => {
          const path = [dir, x.Name].filter(Boolean).join('/')
          return line(
            pathText(x.Name) +
              (!x.IsDir && nativeFor(a.id)?.enabled
                ? btn('Add placeholder', () => nativeAction(a, 'add', { path }), 'cloud-download')
                : '') +
              (!x.IsDir && !a.direct && !a.path && !a.recoveryOnly
                ? btn('Cloud space…', () => providerReview(a.id, path))
                : ''),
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
                ) +
                  (!a.path
                    ? btn(
                        'Keep Offline…',
                        () =>
                          confirmAction(
                            'Keep this version offline?',
                            pathText(a.name + ' / ' + path) +
                              '<p>Save a read-only snapshot on this PC. Floppy downloads ' +
                              bytes(x.Size) +
                              ' twice to verify the bytes. Future cloud changes will not update the snapshot.</p>',
                            'Keep Offline',
                            () => perform('cloud', { method: 'pin', id: a.id, path }, 'Offline copy verified')
                          ),
                        'pin'
                      )
                    : '')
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
function confirmCloudMove(items, account, root, checkSpace = false) {
  if (account.provider && !account.path)
    return planReview(
      items,
      account.id,
      true,
      currentData()?.volume?.id || disks.find((v) => items[0].path.startsWith(v.path))?.id
    )
  confirmAction(
    'Move to ' + account.name + '?',
    items.map((x) => pathText(x.path)).join('') +
      '<p>Floppy will read back each upload and create a shortcut before recycling the original. Mount the same drive letter to open it. Recycle Bin space is still in use.</p>',
    'Upload and recycle',
    () => perform('cloudMove', { id: account.id, items, checkSpace }, 'Moved', () => scanFolder(root)),
    true
  )
}
async function cloudMove(items) {
  const { nativeRoots: roots = [] } = await call('cloud', { method: 'status' })
  const accounts = state.accounts.filter(
    (x) =>
      !x.direct && !x.recoveryOnly && (!roots.length || roots.some((r) => r.account === x.id && r.connected))
  )
  panel(
    'Move to Cloud Drive',
    items.map((x) => pathText(x.path)).join('') +
      (roots.length
        ? '<p>Choose a connected Cloud Files folder. Floppy verifies the copy, placeholder and shortcut before recycling. To move to another account, connect its folder in Cloud Drive first.</p>'
        : '<p>A mounted WinFsp drive pauses during placement. Floppy verifies the copy and shortcut before recycling. Local sync folders only verify local staging.</p>') +
      accounts
        .map((a) => btn(a.name, () => confirmCloudMove(items, a, currentData()?.root), 'cloud-upload'))
        .join(''),
    btn('Add Account…', addAccount, 'plus')
  )
}
async function changeLetter(to) {
  const r = await call('route', { action: 'plan', to })
  confirmAction(
    'Change ' + r.from + ': to ' + r.to + ':?',
    '<p>Close Explorer windows and files. The trial allows writes.</p>' +
      (r.active
        ? '<p>Floppy will pause all mounted accounts, check their folders at the new letter and keep the drive connected on success. A failed check will attempt to restore the previous mount when safe.</p>'
        : '<p>Floppy will temporarily mount the new letter, check account folders and eject before saving.</p>') +
      r.accounts.map((a) => pathText(a.name)).join('') +
      (r.links.length
        ? '<p>Existing shortcuts still point to their original letters. Do not use them if Windows assigns another disk there. After mounting, use Activity to verify files and add a separate shortcut.</p>' +
          r.links.map((x) => pathText(x.shortcut)).join('')
        : ''),
    'Check and save',
    () =>
      perform('route', { action: 'apply', id: r.id }, 'Drive letter saved', () => {
        cloud = null
        render()
      })
  )
}
async function driveMappings() {
  const { last, rollback } = await call('route', { action: 'status' })
  panel(
    'Drive letter history',
    last
      ? line(
          esc(last.from + ': → ' + last.to + ':'),
          esc(last.phase === 'Checking' ? 'Interrupted · check mount' : last.phase)
        ) + last.links.map((x) => pathText(x.shortcut) + pathText(x.cloudTarget)).join('')
      : '<p>No changes yet.</p>',
    btn('Close', closeDialog) +
      (rollback ? btn('Review rollback to ' + rollback + ':…', () => changeLetter(rollback)) : '')
  )
}
let cloudTab = 0
function cloudPage() {
  if (!cloud && !cloudLoading) {
    cloudLoading = true
    call('cloud', { method: 'status' })
      .then((s) => {
        cloud = s
        if (page === 'Cloud Drive') render()
      })
      .catch((e) => {
        cloud = { unavailable: true }
        if (page === 'Cloud Drive') {
          render()
          fail(e)
        }
      })
      .finally(() => (cloudLoading = false))
  }
  const a = state.accounts,
    m = cloud?.letter,
    s = state.settings
  const offline = state.activity.filter((j) => j.type === 'Offline' && !j.pending && !j.removed)
  const add = primary('Add Account…', () => addAccount(), 'plus')
  const intro =
    '<section class="card indent"><div class="row">' +
    badge('hard-drive') +
    '<div><h2>Connect a cloud account</h2><p>Open files on demand without syncing an entire drive. Floppy uploads changes as you save.</p></div></div><div class="stack line" style="align-items:start"><span>' +
    icon('cloud') +
    ' &nbsp; Google Drive, Dropbox, OneDrive, Box, pCloud and Drime</span><span>' +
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
            btn('Eject', () => cloudAction('eject'), 'eject', '', !!cloud.unavailable)
          : primary(
              'Mount in Explorer',
              () => cloudAction('connect'),
              'hard-drive',
              cloud?.native?.enabled || !a.some((x) => !x.direct && !x.recoveryOnly)
            ) + btn('Get WinFsp ↗', () => call('winfsp'), 'download')) +
        btn('Direct Cloud…', direct, 'cloud') +
        '</div><p>' +
        (m
          ? cloud.unavailable
            ? 'Waiting for drive status. Keep Floppy open until it can confirm your saves.'
            : (cloud.pending || 0) +
              ' pending · ' +
              (cloud.uploading || 0) +
              ' uploading · ' +
              (cloud.retrying || 0) +
              ' retrying'
          : cloud?.nativeRoots?.length
            ? cloud.nativeRoots.filter((r) => r.connected).length +
              ' of ' +
              cloud.nativeRoots.length +
              ' Cloud Files folders connected. WinFsp stays paused until all folders disconnect.'
            : 'Choose Cloud Files on a verified account or mount one drive with WinFsp. WinFsp syncs both ways, including deletions.') +
        '</p></section>' +
        tabs(['Accounts', 'Local storage', 'Explorer & search', 'Workspaces'], cloudTab, (i) => {
          cloudTab = i
          render()
        }) +
        (cloudTab === 0
          ? '<section class="card indent"><div class="row spaced"><h2>Accounts</h2>' +
            add +
            '</div>' +
            a
              .map((x) =>
                line(
                  '<b>' +
                    esc(x.label || x.name) +
                    '</b> · ' +
                    esc(x.provider) +
                    (x.recoveryOnly ? ' · Recovery only' : '') +
                    (x.detected && x.detected !== 'Unknown' ? ' · Provider reports ' + esc(x.detected) : '') +
                    (x.subject && !x.recoveryOnly && !x.direct
                      ? btn(
                          nativeFor(x.id)?.enabled
                            ? nativeFor(x.id).connected
                              ? 'Cloud Files · Connected'
                              : 'Cloud Files · Reconnect…'
                            : 'Cloud Files…',
                          () => nativePanel(x),
                          'files',
                          'link'
                        )
                      : '') +
                    (x.label && x.label !== x.name ? ' · Explorer ' + esc(x.name) : '') +
                    (x.direct && ['Drime', 'pCloud'].includes(x.provider) && !x.recoveryOnly
                      ? btn(
                          'Enable drive support…',
                          () =>
                            confirmAction(
                              'Verify this account?',
                              pathText(x.name) +
                                '<p>Check the identity using the current credentials, then enable mounting, offline placeholders and space planning. Mark personal storage separately. Existing files stay in place.</p>',
                              'Verify and enable',
                              () => cloudAction('upgradeProvider', { id: x.id, grant: x.grant })
                            ),
                          'cloud'
                        )
                      : '') +
                    (!x.direct && !x.path
                      ? btn(x.owner || 'Unassigned', () => accountPolicy(x), 'shield', 'link') +
                        (x.subject ? btn('Sign in again', () => addAccount(x), 'key-round', 'link') : '')
                      : '') +
                    (cloud?.issues?.[x.id]
                      ? btn('Retry · ' + cloud.issues[x.id], () => cloudAction('retry', { id: x.id }))
                      : '') +
                    '<br><small>' +
                    (nativeFor(x.id)?.issue
                      ? esc(nativeFor(x.id).issue) + ' · Retrying automatically. '
                      : '') +
                    (cloud?.denied?.[x.id] ? 'Access denied · check sign-in. ' : '') +
                    (cloud?.stale?.[x.id] ? 'Showing cached names · refresh to confirm. ' : '') +
                    (cloud?.ranges?.[x.id] ? 'Range reads unavailable · use a direct download. ' : '') +
                    (cloud?.space?.[x.id]?.stale
                      ? 'Space unavailable'
                      : cloud?.space?.[x.id]?.free != null
                        ? bytes(cloud.space[x.id].free) + ' free'
                        : x.direct
                          ? 'Direct Cloud'
                          : '') +
                    '</small>',
                  (m && !x.direct && !x.recoveryOnly
                    ? btn('Open', () => call('folder', { path: m + '\\' + x.name }), 'folder')
                    : '') +
                    btn('Browse', () => remoteFolder(x, ''), 'folder') +
                    btn(
                      x.recoveryOnly ? 'Enable writes…' : 'Recovery only…',
                      () =>
                        confirmAction(
                          x.recoveryOnly ? 'Enable writes again?' : 'Limit this account to recovery?',
                          pathText(x.name) +
                            (x.recoveryOnly
                              ? '<p>Mounting, uploads and provider changes become available. Automatic retries can resume pending uploads.</p>'
                              : '<p>Exclude this account from Explorer, uploads, retries and provider cleanup. Saved transfers stay queued. Direct Cloud still lets you browse, download and keep verified offline copies.</p>'),
                          x.recoveryOnly ? 'Enable writes' : 'Use recovery only',
                          () =>
                            cloudAction('recoveryMode', {
                              id: x.id,
                              grant: x.grant,
                              enabled: !x.recoveryOnly,
                            })
                        ),
                      'shield',
                      '',
                      nativeFor(x.id)?.enabled
                    ) +
                    btn(
                      'Disconnect',
                      () =>
                        confirmAction(
                          'Disconnect account?',
                          pathText(x.name) +
                            (x.subject
                              ? '<p>Export edits and offline files from this Cloud Files folder first. Disconnecting retires this account ID. A new connection cannot reopen its placeholders.</p>'
                              : ''),
                          'Disconnect',
                          () => cloudAction('remove', x)
                        ),
                      '',
                      '',
                      nativeFor(x.id)?.enabled
                    )
                )
              )
              .join('') +
            '</section>'
          : '') +
        (cloudTab === 2
          ? '<section class="card indent stack"><h2>Explorer &amp; search</h2>' +
            btn('Search saved names…', () => searchNames(), 'search') +
            (m ? btn('Search Files', () => searchCloud(m), 'search') : '') +
            toggle('Mount at launch and resume uploads', s.mount, (v) => setting('mount', v)) +
            toggle('Launch at login', s.login, (v) => setting('login', v)) +
            '<div class="row">Drive letter ' +
            (cloud?.native?.enabled
              ? 'Switch back to WinFsp to change the drive letter.'
              : select('DEFGHIJKLMNOPQRSTUVWXYZ'.split(''), s.letter || 'F', (v) => {
                  render()
                  return changeLetter(v)
                }) + btn('History…', driveMappings)) +
            '</div></section>'
          : '') +
        (cloudTab === 3
          ? '<section class="card indent stack"><h2>Workspaces</h2>' +
            '<p>Use Studio for media and documents, or manage project folders and layouts in Automations.</p>' +
            '<div class="row wrap">' +
            btn('Studio', () => navigate('Studio'), 'wand-sparkles') +
            btn('Automations', () => navigate('Automations'), 'workflow') +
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
                '</div>'
              : '<small>Mount the drive to play or edit cloud movies.</small>') +
            '</section>'
          : '')) +
    ((
      a.length
        ? cloudTab === 1
        : offline.length || cloud?.items?.length || cloud?.pending || cloud?.unavailable
    )
      ? '<section class="card indent">' +
        utilityHeading('database', 'Local cache') +
        '' +
        line(
          bytes(cloud?.bytes) + ' cached · Limit in GiB',
          m ? String(s.cache || 8) : capacity('cache', s.cache)
        ) +
        (!m
          ? toggle('Stream reads without retaining a disk copy', s.stream, (v) => setting('stream', v))
          : '') +
        (cloud?.unavailable ? '<p>Drive heartbeat unavailable. Preserve local edits.</p>' : '') +
        (cloud?.partial || [])
          .map((x) =>
            line(
              pathText(x.name) +
                (x.dirty ? ' · Incomplete edit. Keep the cache and reconnect.' : ' · Partial download'),
              (x.received === null ? 'Unknown' : bytes(x.received)) + ' / ' + bytes(x.size)
            )
          )
          .join('') +
        (cloud?.conflicts || []).map((x) => pathText('Conflict copy · ' + x.copy)).join('') +
        (cloud?.items || [])
          .map((x) =>
            line(
              pathText((x.dirty ? 'Unsent · ' : '') + x.name),
              btn('Preview', () => preview({ ...x, name: base(x.path) })) +
                btn('Save As…', async () => {
                  const folder = await pick()
                  if (folder) await perform('cacheExport', { ...x, folder }, 'Verified local copy')
                }) +
                (!x.dirty && m
                  ? btn('Remove download', () =>
                      confirmAction(
                        'Release this local download?',
                        pathText(x.name) + '<p>Online data stays in place.</p>',
                        'Release',
                        () => cloudAction('release', { entries: [x] })
                      )
                    )
                  : '')
            )
          )
          .join('') +
        '</section><section class="card indent">' +
        utilityHeading('cloud-off', 'Offline copies') +
        '<p>Read-only snapshots remain available after ejecting.</p>' +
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
              pathText(j.pin ? j.accountName + ' / ' + j.source : base(j.source)) +
                '<small>' +
                bytes(j.size) +
                ' · ' +
                date(j.time) +
                '</small>',
              btn('Show', () => call('reveal', { path: j.target })) +
                btn('Remove', () =>
                  confirmAction(
                    'Remove this snapshot?',
                    pathText(j.target) +
                      (j.pin
                        ? '<p>Floppy will read the original from ' +
                          esc(j.accountName) +
                          ' again to check the version and bytes. Only the local snapshot goes to the Recycle Bin.</p>'
                        : ''),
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
let appRequest = 0
async function loadApps() {
  if (appsLoading) return
  const request = ++appRequest,
    epoch = snapshotEpoch
  appsLoading = true
  try {
    const data = await call('apps')
    if (request !== appRequest) return
    apps = data
    appTime = null
    saveInventory('apps', apps, epoch)
    if (page === 'Applications') render()
  } catch (err) {
    if (request === appRequest) fail(err)
  } finally {
    if (request === appRequest) appsLoading = false
  }
}
function applications() {
  if (!apps && !appsLoading) loadApps()
  return (
    '<div class="stack">' +
    hero(
      'Applications',
      (apps?.length || 0) +
        ' installed applications' +
        (appTime ? ' · Saved ' + esc(new Date(appTime).toLocaleString()) : ''),
      true
    ) +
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
    btn('WinGet updates…', reviewUpdates, 'package-search') +
    btn('Windows Settings', () => call('uninstall'), 'external-link') +
    '</div>' +
    (state.removal || [])
      .map((x) =>
        line(
          'Removal review · ' + esc(x.name),
          btn('Check status', () => removalStatus(x))
        )
      )
      .join('') +
    '<div class="card indent">' +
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
                    btn('Data and startup…', () => applicationDetails(x)) +
                    btn('Repair or reset…', () =>
                      confirmAction(
                        'Review Windows repair options?',
                        pathText(x.name) +
                          '<p>Choose this app in Installed apps. If Advanced options is available, try Repair first. Reset may erase your app data, settings and sign-in. Back up personal files before continuing.</p>',
                        'Open Installed apps',
                        () => call('uninstall')
                      )
                    ) +
                    handoff('Store updates', 'updates') +
                    btn(
                      'Uninstall…',
                      () =>
                        confirmAction(
                          'Remove ' + x.name + '?',
                          '<p>Choose the application in Windows Settings and use its registered uninstaller. Return here to check whether the registration is gone and inspect dedicated caches. A folder archive cannot restore services or registration.</p>',
                          'Open Settings',
                          async () => {
                            const item = await call('beginRemoval', x)
                            await navigate('Applications')
                            await removalStatus(item)
                          }
                        ),
                      'external-link',
                      '',
                      x.running
                    ) +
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
  const t = (label, key, def = false) => toggle(label, s[key] ?? def, (v) => setting(key, v))
  const diagnostics = () =>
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
  const sections = {
    Appearance: () => appearanceControls(s),
    Desktop: () =>
      t('Reduce motion in Floppy', 'reduceMotion') +
      line(
        'Action Ring from any app',
        btn('Show Action Ring', () => call('ring'), 'circle-dot')
      ) +
      line(
        'Global command shortcut',
        select(['Off', 'Ctrl+Shift+Space', 'Ctrl+Alt+F', 'Ctrl+Alt+P'], s.hotkey || 'Ctrl+Shift+Space', (v) =>
          setting('hotkey', v)
        )
      ) +
      line(
        'When the shortcut is pressed',
        select(
          ['Action Ring', 'Commands', 'Starter', 'Explorer selection'],
          s.shortcutAction || (s.hotkey ? 'Commands' : 'Action Ring'),
          (v) => setting('shortcutAction', v)
        )
      ) +
      '<small>Explorer selection checks only the foreground Explorer window when you press the shortcut. With no selection, Starter opens.</small>' +
      t('Show a drop tray at the top edge of the screen', 'edge') +
      t('Launch at login', 'login') +
      utilityHeading('folders', 'File Explorer') +
      (sys.modernExplorer || s.modernExplorer
        ? t('Register signed Quick Actions for files and folders in Windows 11 Explorer', 'modernExplorer')
        : '') +
      t('Add Floppy Quick Actions for one file in Explorer’s classic right-click menu', 'explorerCommand') +
      t('Add Quick Actions to Explorer’s Send to menu', 'quickSend') +
      t('Add Organize with Floppy to Explorer’s Send to menu', 'sendTo') +
      btn('Open Desktop Utilities', () => navigate('Starter'), 'panels-top-left'),
    'System tray': () => trayControls(s, t),
    Files: () =>
      launchControls(s) +
      line(
        'Minimum duplicate size',
        select(
          ['Any size', '1 MB', '10 MB', '100 MB'],
          s.duplicateSize || 'Any size',
          async (v) => {
            await setting('duplicateSize', v)
            if (scanData) delete scanData.matches
          },
          'duplicateSize'
        )
      ) +
      btn('Review Permissions', permissionsGuide, 'shield-check') +
      '<h3>Saved scans</h3>' +
      t('Reopen the last completed scans', 'snapshots', true) +
      '<small>Local snapshots include paths, dates, file sizes and duplicate results. Turning this off clears saved scans. Current results and activity receipts stay intact.</small>' +
      btn(
        'Clear Saved Scans',
        () =>
          confirmAction(
            'Clear saved scans?',
            '<p>Remove saved file lists, comparisons, storage measurements and application inventories from this PC.</p>',
            'Clear',
            async () => {
              snapshotEpoch++
              await call('clearScans')
              toast('Saved scans cleared')
            },
            true
          ),
        'trash-2'
      ) +
      t('Auto-rescan while organizing', 'auto') +
      line(
        'Cloud bandwidth limit · MiB/s',
        select(
          ['Unlimited', '1', '2', '4', '5', '10', '20', '50', '100'],
          String(s.speed || 'Unlimited'),
          (v) => setting('speed', +v || 0)
        )
      ) +
      t('Pause new cloud transfers on metered networks', 'metered') +
      '<h3>Exclusions</h3>' +
      btn(
        'Exclude folder…',
        async () => {
          const path = await pick()
          if (path) {
            await setting('exclude', [...new Set([...(s.exclude || []), path])])
            scanData = null
            render()
          }
        },
        'folder-minus'
      ) +
      (s.exclude || [])
        .map((path) =>
          line(
            pathText(path),
            btn('Include again', async () => {
              await setting(
                'exclude',
                s.exclude.filter((x) => x !== path)
              )
              render()
            })
          )
        )
        .join('') +
      (!(s.exclude || []).length ? '<small>No custom exclusions</small>' : ''),
    Storage: () =>
      '<h3>Graphs</h3>' +
      line(
        'Disk usage',
        select(['Ring', 'Bars'], s.diskChart || 'Ring', (v) => setting('diskChart', v), 'diskChart')
      ) +
      line(
        'Rings and bubbles',
        select(['3D', 'Flat'], s.depth || '3D', (v) => setting('depth', v), 'depth')
      ) +
      line(
        'Space Map',
        select(
          ['Bubbles', 'Treemap', 'Ring', 'Bars', 'List'],
          mapMode,
          async (v) => {
            await setting('mapMode', v)
            mapMode = v
          },
          'mapStyle'
        )
      ) +
      '<h3>Free space</h3>' +
      t('Keep 30 days of local space history', 'recordSpace', true) +
      btn('Free space history', () => freeHistory(), 'history') +
      btn('Widget and low space alerts', () => showPlan(), 'bell'),
    Privacy: () =>
      btn('Permissions', permissionsGuide, 'shield-check') +
      '<small>Activity stores paths, file hashes and job metadata locally. Vault keys stay in memory until you lock the vault or quit.</small>' +
      line(
        'Vault preview limit · MiB',
        select(['1', '4', '8', '16', '32'], String(s.preview || 8), (v) => setting('preview', +v))
      ) +
      state.unlocked
        .map((path) =>
          btn('Lock Vault · ' + base(path), () => perform('lock', { path }, 'Vault locked'), 'lock')
        )
        .join('') +
      btn('Show Activity Folder', () => call('activityFolder'), 'folder') +
      btn('Windows privacy', () => call('privacySettings'), 'external-link'),
    Diagnostics: () =>
      line(
        'Floppy ' + esc(sys.version),
        btn('Check for Updates…', () => call('checkUpdates'), 'download')
      ) +
      t('Automatically check GitHub for updates at launch and every six hours', 'automaticUpdates', true) +
      line(
        'Local diagnostics',
        btn('Preview', () => panel('Diagnostics', '<pre>' + esc(diagnostics()) + '</pre>'), 'info')
      ) +
      btn(
        'Copy Diagnostics',
        async () => {
          await call('clipboard', { text: diagnostics() })
          toast('Diagnostics copied')
        },
        'copy'
      ) +
      btn(
        'Reset Preferences…',
        () =>
          confirmAction(
            'Reset preferences?',
            '<p>Restore default colors, graphs, desktop shortcut and tray controls. Stop automatic launch scans and comparisons and reset transfer limits. Files, exclusions, saved scans, accounts and integrations stay in place.</p>',
            'Reset',
            async () => {
              state.settings = await call('settings', {
                theme: 'system',
                lightTheme: 'Retro Beige',
                darkTheme: 'Emerald',
                tray: true,
                edge: false,
                reduceMotion: false,
                hotkey: 'Ctrl+Shift+Space',
                shortcutAction: 'Action Ring',
                trayTab: 'Shortcuts',
                trayValue: 'Free space',
                trayRate: 5,
                gaugeCPU: true,
                gaugeGPU: true,
                gaugeRAM: true,
                trayLink0: true,
                trayLink1: true,
                trayLink2: true,
                trayLink3: true,
                trayLink4: false,
                trayLink5: false,
                depth: '3D',
                mapMode: 'Bubbles',
                diskChart: 'Ring',
                measure: false,
                scan: false,
                compareLocal: false,
                auto: false,
                speed: 0,
                metered: false,
              })
              editMode = undefined
              mapMode = 'Bubbles'
              render()
              toast('Preferences reset')
            }
          ),
        'rotate-ccw'
      ) +
      btn(
        'Export activity receipts…',
        async () => {
          const folder = await pick()
          if (folder)
            confirmAction(
              'Export activity history?',
              pathText(folder) +
                '<p>Includes local paths, remote names, checksums and recovery status. Store the JSON privately.</p>',
              'Export',
              () =>
                perform('exportReceipts', { folder }, 'Export verified', (path) => call('reveal', { path }))
            )
        },
        'download'
      ) +
      btn('Show Offline Reader', () => call('reader'), 'folder') +
      '',
  }
  return (
    '<div class="stack"><div class="row spaced">' +
    hero('Settings', '', true) +
    primary('Done', doneSettings, 'check') +
    '</div><div role="group" aria-label="Settings sections" class="settingsNav">' +
    Object.keys(sections)
      .map((name) =>
        btn(
          name,
          () => {
            settingsTab = name
            render()
            $('.settingsNav .tint').focus()
          },
          '',
          settingsTab === name ? 'tint' : 'flat'
        ).replace('<button ', '<button aria-pressed="' + (settingsTab === name) + '" ')
      )
      .join('') +
    '</div><section class="card indent stack"><h2>' +
    settingsTab +
    '</h2>' +
    sections[settingsTab]() +
    '</section><div class="row spaced wrap"><small>Floppy for Windows · ' +
    esc(sys.version) +
    '</small>' +
    (sys.activation
      ? btn('Device activation…', () => activationPanel())
      : btn('Preview offers and seats', () => offerPanel())) +
    btn('Quit Floppy', () => call('quit'), 'power') +
    '</div></div>'
  )
}
function help() {
  panel(
    'Floppy for Windows',
    '<p>Scan files, verify a copy and restore it to a separate folder before removing anything. Keep independent backups. For cloud mounting install WinFsp and wait for uploads before ejecting.</p>' +
      Object.entries({
        'Explore Floppy': 'Ctrl Shift K',
        'Read status': 'Ctrl Shift I',
        Settings: 'Ctrl ,',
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
    btn('Explore Floppy', exploreFloppy, 'search') + btn('Settings', () => settingsOpen(), 'settings')
  )
}
document.addEventListener('keydown', async (e) => {
  if ((e.ctrlKey || e.metaKey) && e.shiftKey && e.key.toLowerCase() === 'i') {
    e.preventDefault()
    announce(statusSummary())
    return
  }
  if (e.key === 'Escape' && !modal.open && $('#scanning')) {
    e.preventDefault()
    await controlScan('cancel')
    return
  }
  if (modal.open) return
  const key = e.key.toLowerCase()
  if (['escape', 'backspace', 'c', 'v', 'n'].includes(key)) return fileShortcut(e, key)
  if (e.ctrlKey || e.metaKey) {
    const handlers = {
      p: () => e.shiftKey && palette(),
      o: chooseScan,
      u: chooseCopy,
      k: e.shiftKey ? exploreFloppy : connect,
      ',': () => settingsOpen(),
      r: () => e.shiftKey && restoreFiles(),
      f: async () => {
        if (!$('input[type=search]') && scanData) await navigate('Files')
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
        if (page === 'Settings') return doneSettings()
        if (stack.length) {
          restoreMap(stack.pop().previous)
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
  } else if (key === 'f2' && selected.size && $('#rows')) {
    e.preventDefault()
    organizePanel([...selected])
    $('#f0').value = ''
    $('#n0').select()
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
  mapMode = state.settings.mapMode || 'Bubbles'
  render()
  await loadDisks().catch(fail)
  const fresh = !state.settings.id
  await explorerSelection().catch(fail)
  if (fresh && !modal.open) getStarted()
  for (const name of ['online', 'offline'])
    window.addEventListener(name, () => call('network', { online: navigator.onLine }))
  if (!fresh) await reopenScans()
  setInterval(async () => {
    if (modal.open || busy) return
    if (page === 'Cloud Drive' && cloud?.letter && !main.contains(document.activeElement)) {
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
      scanFolder(scanData.root, false, true).catch(fail)
  }, 60000)
}
start().catch(fail)

function remoteUsage(account, dir, items) {
  const files = items
    .filter((x) => !x.IsDir && Number.isSafeInteger(x.Size) && x.Size > 0)
    .sort((a, b) => b.Size - a.Size)
  const groups = Map.groupBy(files, (x) => x.Size)
  const path = (x) => [dir, x.Name].filter(Boolean).join('/')
  const inspect = (x, y) =>
    confirmAction(
      'Compare both files?',
      pathText(path(x)) +
        pathText(path(y)) +
        '<p>Read ' +
        bytes(2 * x.Size) +
        ' over the network and compare full SHA-256 hashes. No local space will be released.</p>',
      'Read both',
      () =>
        perform(
          'cloud',
          { method: 'compare', id: account.id, paths: [path(x), path(y)], size: x.Size },
          null,
          (r) => {
            panel(
              r.match ? 'Matching contents' : 'Different contents',
              r.paths.map((name, i) => pathText(name) + pathText(r.hashes[i])).join('') +
                '<p>The comparison describes these versions at the time of the check. Cloud changes require a fresh review. Keep shared files and anything you do not own.</p>',
              btn('Back', () => remoteUsage(account, dir, items)) +
                (r.match && !account.direct && !account.path
                  ? btn('Review second file…', () => providerReview(account.id, r.paths[1]))
                  : '')
            )
          }
        )
    )
  panel(
    'Cloud space · ' + (account.label || account.name),
    pathText(dir || account.name) +
      '<p>Largest files in this folder only · ' +
      bytes(files.reduce((s, x) => s + x.Size, 0)) +
      ' listed. Shared or recycled items can affect quota differently. Equal size alone does not prove a duplicate.</p>' +
      files
        .slice(0, 200)
        .map((x) => {
          const first = groups.get(x.Size)[0]
          return line(
            pathText(x.Name) + bytes(x.Size),
            x !== first ? btn('Compare with ' + first.Name, () => inspect(first, x)) : ''
          )
        })
        .join(''),
    btn('Back', () => remoteFolder(account, dir)),
    740
  )
}

async function nativeAction(account, op, extra = {}) {
  const result = await call('cloud', { method: 'native', id: account.id, grant: account.grant, op, ...extra })
  if (op === 'export') await call('reveal', { path: result })
  await refresh()
  cloud = await call('cloud', { method: 'status' })
  render()
  if (op === 'rollback') {
    closeDialog()
    return
  }
  return nativePanel(account)
}
function treeControls(a, r) {
  return r.trees
    .map((t) => {
      const control = (label, op) => btn(label, () => nativeAction(a, op, { treeID: t.id }))
      return (
        '<section class="card indent">' +
        line(
          pathText(t.dir || a.name) +
            '<small>' +
            esc(t.phase) +
            ' · ' +
            t.checked +
            ' checked · ' +
            t.added +
            ' added · ' +
            t.skipped +
            ' skipped</small>',
          (t.phase === 'Scanning' || t.phase === 'Waiting'
            ? control('Pause', 'pauseTree')
            : control(t.phase === 'Complete' ? 'Check now' : 'Resume', 'scan')) +
            (t.phase === 'Paused' && t.error ? control('Skip item', 'skipTree') : '') +
            btn('Unlink…', () =>
              confirmAction(
                'Stop checking this folder?',
                pathText(t.dir || a.name) + '<p>All existing files and placeholders stay in place.</p>',
                'Unlink',
                () => nativeAction(a, 'unlink', { treeID: t.id })
              )
            )
        ) +
        (t.error ? '<p role="alert">' + esc(t.error) + '</p>' : '') +
        (t.issues.length
          ? '<details><summary>Skipped items · first 20</summary>' +
            t.issues.map((x) => line(pathText(x.path), esc(x.why))).join('') +
            '</details>'
          : '') +
        '</section>'
      )
    })
    .join('')
}
async function nativePanel(a, offset = 0) {
  let r = nativeFor(a.id)
  if (r?.enabled && (!r.files || (r.count != null && offset !== r.offset))) {
    const marker = $('#dialogTitle')
    r = await call('cloud', { method: 'nativePage', id: a.id, grant: a.grant, offset })
    if (marker !== $('#dialogTitle')) return
    offset = r.offset
  }
  const count = r?.count ?? r?.files?.length

  if (!r?.enabled) {
    panel(
      'Connect Cloud Files',
      pathText(a.name) +
        '<p>Use a fixed NTFS disk. Each account opens in its own folder. Other native accounts stay connected. The first connection pauses the entire WinFsp drive. Close open files first. Existing drive-letter shortcuts need WinFsp again.</p><p>Browse to link folders or choose individual files. Explorer can download content on open. Automatic saves start off. Export any local edits before switching back. The separate folder and its contents remain on disk.</p><label><input type="checkbox" id="cloudPreviews"> Allow background preview and search requests</label>',
      btn('Cancel', closeDialog) +
        primary('Connect this account', () =>
          nativeAction(a, 'enable', { previews: $('#cloudPreviews').checked })
        )
    )
    return
  }
  panel(
    'Cloud Files · ' + a.name,
    pathText(r.folder) +
      '<p>' +
      (r.connected ? 'Connected' : 'Disconnected') +
      ' · ' +
      (r.previews ? 'Preview requests allowed' : 'Background preview requests limited') +
      '. Refresh to check changes. Export edits to keep a separate copy.</p>' +
      btn('Browse', () => remoteFolder(a, ''), 'folder') +
      btn('Open in Explorer', () => call('folder', { path: r.folder }), 'folder-open') +
      btn('Refresh status', () => nativeAction(a, 'refresh'), 'refresh-cw') +
      btn('From verified uploads…', () => nativeReceipts(a, r), 'file-check') +
      btn(r.writeback ? 'Stop automatic saves' : 'Automatic saves…', () =>
        r.writeback
          ? nativeAction(a, 'writeback', { writeback: false })
          : confirmAction(
              'Save edits automatically?',
              pathText(a.name) +
                '<p>After you close a changed placeholder, Floppy will stage its contents locally and upload a separate version to Floppy Archive on this account. This includes current edits. It keeps the original cloud file. A newer local edit, a replacement file or a failed readback needs review. Deletions and unrelated local files are never uploaded.</p>',
              'Enable automatic saves',
              () => nativeAction(a, 'writeback', { writeback: true })
            )
      ) +
      '<p>' +
      count +
      ' placeholders · ' +
      (r.checking ? r.checking + ' awaiting local checks · ' : '') +
      (r.writeback ? 'Automatic version saves on' : 'Automatic saves off') +
      '</p>' +
      (r.usage
        ? '<p>Clean cache ' +
          bytes(r.usage.clean) +
          ' · Pinned ' +
          bytes(r.usage.pinned) +
          ' · Edited ' +
          bytes(r.usage.dirty) +
          ' · Staged ' +
          bytes(r.usage.staged) +
          '</p>' +
          btn(r.manageCache ? 'Stop automatic cache release' : 'Manage clean cache…', () =>
            r.manageCache
              ? nativeAction(a, 'manageCache', { manageCache: false })
              : confirmAction(
                  'Release older downloads?',
                  pathText(r.folder) +
                    '<p>Above the configured cache limit, Floppy will check the remote version and release older complete, clean, unpinned downloads. Open them online to download again. Partial files and edits stay here.</p>',
                  'Enable automatic release',
                  () => nativeAction(a, 'manageCache', { manageCache: true })
                )
          )
        : '') +
      treeControls(a, r) +
      (count > 75
        ? line(
            offset + 1 + '–' + Math.min(offset + 75, count),
            btn('Previous', () => nativePanel(a, offset - 75), '', '', !offset) +
              btn('Next', () => nativePanel(a, offset + 75), '', '', offset + 75 >= count)
          )
        : '') +
      r.files
        .slice(r.count == null ? offset : 0, r.count == null ? offset + 75 : 75)
        .map((x) => {
          const pending = r.edits.find((j) => j.id === x.id)
          const act = (name, op) => btn(name, () => nativeAction(a, op, { file: x.id }))
          return line(
            pathText(x.name) +
              '<small>' +
              (x.missing
                ? 'Unavailable or replaced'
                : !x.clean
                  ? 'Review local changes'
                  : x.pinned && x.pinVerified && x.bytes >= x.size
                    ? 'Available offline'
                    : x.pinned
                      ? 'Pin incomplete'
                      : x.bytes >= x.size
                        ? 'On this PC'
                        : x.bytes
                          ? 'Partially available'
                          : 'Available online') +
              '</small>' +
              (pending
                ? '<small>' + esc(pending.error || pending.phase) + '</small>' + pathText(pending.source)
                : ''),
            (pending
              ? act('Retry version', 'saveVersion') +
                btn('Keep both…', () =>
                  confirmAction(
                    'Keep the staged copy?',
                    pathText(pending.source) +
                      '<p>The stage stays on disk. Disable automatic saves first if you want to leave this file local.</p>',
                    'Keep separate',
                    () => nativeAction(a, 'keepStage', { file: x.id })
                  )
                )
              : !x.clean && !x.missing
                ? btn('Save version…', () =>
                    confirmAction(
                      'Upload a separate version?',
                      pathText(x.name) +
                        '<p>Floppy will save to Floppy Archive on ' +
                        esc(a.name) +
                        ' and read back the entire upload before updating the placeholder. The previous cloud file is kept.</p>',
                      'Save version',
                      () => nativeAction(a, 'saveVersion', { file: x.id })
                    )
                  )
                : '') +
              (x.clean
                ? x.pinned
                  ? (!x.pinVerified || x.bytes < x.size ? act('Verify pin', 'pin') : '') +
                    act('Unpin', 'unpin')
                  : btn('Keep on this device', () =>
                      confirmAction(
                        'Download and verify?',
                        pathText(x.name) +
                          '<p>Floppy will hydrate this placeholder and read the cloud version independently to verify every byte. Up to ' +
                          bytes(x.size * 2) +
                          ' may be transferred. Keep 1 GiB available for local writes.</p>',
                        'Pin and verify',
                        () => nativeAction(a, 'pin', { file: x.id })
                      )
                    ) + (x.bytes >= x.size ? act('Free up space', 'release') : '')
                : '') +
              btn(
                'Export copy…',
                async () => {
                  const destination = await pick()
                  if (destination) await nativeAction(a, 'export', { file: x.id, destination })
                },
                'download',
                '',
                x.missing
              )
          )
        })
        .join(''),
    btn('Disconnect this folder…', () =>
      confirmAction(
        'Disconnect Cloud Files?',
        '<p>Export any edits first. The folder stays registered and offline. ' +
          ((cloud?.nativeRoots?.length || 0) > 1
            ? 'Other native folders stay connected. WinFsp stays paused until the last folder disconnects.'
            : r.resumeWinFsp
              ? 'Floppy will try to restore the previously mounted WinFsp drive.'
              : 'WinFsp will stay unmounted until you connect it.') +
          '</p>',
        'Disconnect folder',
        () => nativeAction(a, 'rollback')
      )
    ) + btn('Done', closeDialog),
    740
  )
}

async function nativeReceipts(a, r) {
  const marker = $('#dialogTitle')
  const eligible = state.activity.filter(
    (x) =>
      x.type === 'Verified upload' &&
      x.account === a.id &&
      x.grant === a.grant &&
      x.subject === a.subject &&
      x.hash &&
      x.version &&
      /\.(pdf|txt|csv|md|json|rtf|odt|ods|odp|docx|xlsx|pptx|jpg|jpeg|png|gif|webp|heic|mp4|mkv|mov|webm|wav|flac|mp3|m4a|zip|7z|tar|gz)$/i.test(
        x.remote
      )
  )
  const candidates = []
  for (let i = 0; i < eligible.length && candidates.length < 100; i += 500) {
    const batch = eligible.slice(i, i + 500)
    const { mapped } = await call('cloud', {
      method: 'nativePage',
      id: a.id,
      grant: a.grant,
      paths: batch.map((x) => x.remote),
    })
    if (marker !== $('#dialogTitle')) return
    const existing = new Set(mapped)
    candidates.push(...batch.filter((x) => !existing.has(x.remote)))
  }
  panel(
    'From verified uploads',
    '<p>Choose a file from this account. Floppy reads the full remote file again before creating a placeholder. Original files and WinFsp shortcuts stay in place.</p>' +
      (candidates
        .slice(0, 100)
        .map((x) =>
          line(
            pathText(x.remote) + bytes(x.size),
            btn('Review…', () =>
              confirmAction(
                'Add verified placeholder?',
                pathText(x.remote) +
                  '<p>Read ' +
                  bytes(x.size) +
                  ' to verify the stored copy. Opening the placeholder can download it again.</p>',
                'Verify and add',
                () => nativeAction(a, 'migrate', { receipt: x.id })
              )
            )
          )
        )
        .join('') || '<p>No eligible uploads. Browse this account to choose a file.</p>'),
    btn('Back', () => nativePanel(a)),
    740
  )
}
