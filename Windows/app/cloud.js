const { spawn } = require('child_process'),
  fs = require('fs'),
  p = require('path'),
  c = require('crypto')
const { uid, ordinary, check, safe, stamp } = require('./files')
const delay = (ms) => new Promise((r) => setTimeout(r, ms))
const backends = {
  'Google Drive': 'drive',
  Dropbox: 'dropbox',
  OneDrive: 'onedrive',
  Box: 'box',
  pCloud: 'pcloud',
  Drime: 'drime',
  Nextcloud: 'webdav',
  WebDAV: 'webdav',
  'Local folder': 'alias',
  S3: 's3',
  'Google Cloud Storage': 'google cloud storage',
}
function endpoint(str) {
  const url = new URL(str)
  check(
    url.protocol === 'https:' && !url.username && !url.password && !url.hash && !url.search,
    'Enter an HTTPS server without credentials or query parameters.'
  )
  return url.href
}
function cached(root) {
  const meta = p.join(root, 'vfsMeta', 'floppy'),
    partial = [],
    items = []
  let bytes = 0,
    pending = 0
  if (fs.existsSync(meta))
    for (const name of fs.readdirSync(meta, { recursive: true })) {
      const path = p.join(meta, name),
        s = fs.lstatSync(path)
      if (s.isDirectory()) continue
      check(s.isFile(), 'Unexpected cache entry.')
      const body = fs.readFileSync(path)
      const { Dirty, Size, Rs } = JSON.parse(body)
      check(
        typeof Dirty === 'boolean' && Number.isSafeInteger(Size) && Size >= 0,
        'Unknown cache state. Preserve the cache.'
      )
      const file = p.join(root, 'vfs', 'floppy', name)
      if (Dirty) pending++
      if (!fs.existsSync(file)) {
        check(!Dirty, 'Missing unsent copy. Preserve the cache.')
        continue
      }
      const stat = fs.lstatSync(file)
      check(stat.isFile())
      bytes += stat.blocks ? stat.blocks * 512 : stat.size
      if (Size === stat.size && (!Size || (Rs?.length === 1 && Rs[0].Pos === 0 && Rs[0].Size === Size)))
        items.push({
          path: file,
          name,
          size: Size,
          dirty: Dirty,
          metadata: c.hash('sha256', body),
          identity: stamp(file),
        })
      else {
        let received = 0,
          last = 0
        const known =
          Array.isArray(Rs) &&
          Rs.every((r) => {
            const valid =
              Number.isSafeInteger(r.Pos) &&
              Number.isSafeInteger(r.Size) &&
              r.Pos >= last &&
              r.Size > 0 &&
              r.Pos + r.Size <= Size
            last = r.Pos + r.Size
            received += r.Size
            return valid
          })
        partial.push({ name, size: Size, received: known ? received : null, dirty: Dirty })
      }
    }
  return { partial, bytes, pending, items: items.sort((a, b) => Number(b.dirty) - Number(a.dirty)) }
}
// An absent or malformed heartbeat must never count as a clean queue.
function heartbeat(live, now = Date.now()) {
  try {
    const stat = fs.lstatSync(live)
    if (stat.isFile() && stat.size <= 1024 * 1024 && Math.abs(now - stat.mtimeMs) < 30000) {
      const value = JSON.parse(fs.readFileSync(live))
      if (['pending', 'uploading', 'retrying'].every((k) => Number.isSafeInteger(value[k]) && value[k] >= 0))
        return value
    }
  } catch {
    // The helper may be starting or replacing its report.
  }
  return { unavailable: true }
}
function drive({
  root,
  db,
  safeStorage,
  shell,
  bin,
  notify = () => {},
  allowed,
  checkNetwork,
  spawnHelper = spawn,
}) {
  const config = p.join(root, 'connections.conf'),
    cache = p.join(root, 'Cache'),
    live = p.join(root, 'Live.json'),
    key = p.join(root, 'key.bin')
  const processes = new Map(),
    commands = new Map()
  let mount,
    letter,
    login,
    signIn,
    checking,
    changing = false
  let cancellations = 0,
    mountId = 0
  const accounts = () => db.list('accounts'),
    settings = () => db.get('settings', 'user') || {}
  const mountable = () => accounts().filter((a) => !a.direct && !a.recoveryOnly)
  function start(args, options = [], mounting = false, extra = {}, file = config) {
    check(safeStorage.isEncryptionAvailable(), 'Windows credential encryption unavailable.')
    if (!fs.existsSync(key)) {
      check(!fs.existsSync(config), 'Missing configuration key.')
      fs.writeFileSync(key, safeStorage.encryptString(c.randomBytes(32).toString('hex')), {
        flag: 'wx',
        mode: 0o600,
      })
    }
    const env = { ...process.env }
    for (const k in env) if (/^(RCLONE_|FLOPPY_)/i.test(k)) delete env[k]
    env.FLOPPY_KEY = safeStorage.decryptString(fs.readFileSync(key))
    env.FLOPPY_OPTIONS = JSON.stringify(options)
    Object.assign(env, extra)
    if (mounting) {
      env.FLOPPY_ACCOUNT_IDS = JSON.stringify(Object.fromEntries(mountable().map((a) => [a.name, a.id])))
      env.FLOPPY_ACCOUNT_GRANTS = JSON.stringify(
        Object.fromEntries(mountable().map((a) => [a.id, a.grant || a.id]))
      )
      env.FLOPPY_RANGE_READS = '1'

      env.FLOPPY_STATUS_DIR = root
      env.FLOPPY_REMOTES = mountable()
        .map((x) => x.id)
        .join(' ')
    }
    const limit = settings().speed
    return spawnHelper(
      bin,
      [
        '--config',
        file,
        '--cache-dir',
        cache,
        '--ask-password=false',
        '--contimeout',
        '15s',
        '--timeout',
        '1m',
        '--retries',
        '3',
        ...(limit ? ['--bwlimit', limit + 'M'] : []),
        ...args,
      ],
      { env, windowsHide: true }
    )
  }
  function run(args, opts = [], stdin = '', binary = false, env = {}, file = config) {
    const arg = args[0] === 'copyto' ? args[2] : args[1]
    const scope = file === config && typeof arg === 'string' && arg.match(/^(f[0-9a-f]{32}):/)?.[1]
    if (!scope) return execute(args, opts, stdin, binary, env, file, '')
    const generation = cancellations
    const prior = commands.get(scope) || Promise.resolve()
    const job = prior
      .then(() => {
        check(generation === cancellations, 'Operation stopped.')
        check(!changing && !mount && db.get('accounts', scope), 'Connection changed.')
        return execute(args, opts, stdin, binary, { ...env, FLOPPY_SCOPE: scope }, file, scope)
      })
      .finally(() => {
        if (commands.get(scope) === tail) commands.delete(scope)
      })
    const tail = job.catch(() => {})
    commands.set(scope, tail)
    return job
  }
  function execute(args, opts, stdin, binary, env, file, scope) {
    return new Promise((resolve, reject) => {
      check(!processes.has('') && (scope || !processes.size), 'Finish the active cloud operation first.')
      const proc = start(args, opts, false, env, file)
      if (['about', 'floppy-tree', 'floppy-range', 'floppy-page'].includes(args[0])) {
        const timeout = setTimeout(
          () => proc.kill(),
          args[0] === 'about'
            ? 18000
            : args[0] === 'floppy-range' && JSON.parse(stdin).Digest
              ? 3600000
              : 39000
        )
        proc.once('close', () => clearTimeout(timeout))
      }
      processes.set(scope, proc)
      proc.quota = args[0] === 'about'
      let length = 0,
        oversized = false
      let data = [],
        log = '',
        opened = false
      proc.stdin.on('error', () => {})
      proc.stdin.end(stdin)
      proc.on('error', (error) => {
        if (processes.get(scope) === proc) processes.delete(scope)
        reject(error)
      })
      proc.stdout.on('data', (d) => {
        if (typeof binary === 'function') binary(d)
        else {
          length += d.length
          if (length > (binary ? 8 : 64) * 1024 * 1024) {
            proc.kill()
            oversized = true
            return
          }
          data.push(d)
        }
      })
      proc.stderr.on('data', (d) => {
        log = (log + d).slice(-4096)
        const match = log.match(/http:\/\/(?:127\.0\.0\.1|localhost):\d+\/auth\?state=[A-Za-z0-9_%=-]+/)
        if (!opened && match && args[1] === 'create') {
          opened = true
          signIn = { proc, url: match[0] }
          notify({ signIn: 'waiting' })
          shell.openExternal(signIn.url).catch(() => {
            if (signIn?.proc === proc) notify({ signIn: 'reopen' })
          })
        }
      })
      proc.on('close', (code) => {
        if (signIn?.proc === proc) {
          signIn = null
          notify({ signIn: 'ended' })
        }
        if (processes.get(scope) === proc) processes.delete(scope)
        if (oversized)
          return reject(Error('Response too large. Use a smaller folder or check range support.'))
        if (code === 0) resolve(binary ? Buffer.concat(data) : Buffer.concat(data).toString())
        else
          reject(
            Error(
              'Cloud operation failed. Check credentials, connection, folder permissions and available space.'
            )
          )
      })
    })
  }
  const catalog = require('./catalog')(db, async (id, dir) =>
    JSON.parse(await run(['lsjson', remote(id, dir)]))
  )
  function status() {
    const report = mount ? heartbeat(live) : {}
    for (const id of Object.keys(report.denied || {})) if (report.denied[id]) catalog.purge(id)
    const local = cached(cache)
    const conflicts = p.join(cache, 'FloppyConflicts')
    if (fs.existsSync(conflicts))
      local.conflicts = fs
        .readdirSync(conflicts)
        .filter((n) => /^[a-f0-9]{64}\.json$/.test(n))
        .map((n) => JSON.parse(fs.readFileSync(p.join(conflicts, n))))
    return {
      ...report,
      native: nativeRoot.status(),
      nativeRoots: nativeRoot.summaries(),
      letter: mount ? letter : null,
      ...local,
      pending: Math.max(local.pending, report.pending || 0),
    }
  }
  async function add(x) {
    check(
      !changing &&
        !mount &&
        !processes.size &&
        !commands.size &&
        !login &&
        !queue.busy() &&
        !direct.downloading(),
      'Eject and finish all transfers before connecting.'
    )
    changing = true
    try {
      return await configure(x)
    } finally {
      changing = false
    }
  }
  async function configure(x) {
    check(
      !mount && !processes.size && !commands.size && !login && !queue.busy(),
      'Finish transfers and eject the drive before changing accounts.'
    )
    check(Object.hasOwn(backends, x.provider), 'Unsupported provider.')
    const prior = x.renew ? db.get('accounts', x.renew) : null
    if (x.renew)
      check(
        prior && prior.provider === x.provider && !prior.path && !prior.direct,
        'Choose the original account.'
      )
    const id = prior?.id || 'f' + uid().replaceAll('-', '').toLowerCase(),
      provider = x.provider,
      backend = backends[provider]
    const name = prior?.name || safe(x.name.trim())
    check(
      backend &&
        !/[="]/.test(name) &&
        !accounts().some((a) => a.id !== id && a.name.toLowerCase() === name.toLowerCase()),
      'Choose a unique account name.'
    )
    const opts = []
    if (['drive', 'dropbox', 'onedrive', 'box', 'pcloud', 'google cloud storage'].includes(backend))
      opts.push('config_is_local', 'true', 'config_auth_no_browser', 'true')
    if (backend === 'alias') {
      const source = ordinary(x.path)
      check(
        root !== source && !root.startsWith(source + p.sep) && !source.startsWith(root + p.sep),
        'Choose a folder outside Floppy data.'
      )
      opts.push('remote', source)
    } else if (backend === 'webdav') {
      if (provider === 'Nextcloud' && !x.password && !x.user) {
        login = new AbortController()
        try {
          Object.assign(
            x,
            await require('./nextcloud')(x.url, (url) => shell.openExternal(url), login.signal)
          )
        } finally {
          login = null
        }
      }
      check(x.user && x.password, 'Enter your username and app password.')
      opts.push(
        'url',
        endpoint(x.url),
        'vendor',
        provider === 'Nextcloud' ? 'nextcloud' : 'other',
        'user',
        x.user,
        'pass',
        (await run(['obscure', '-'], [], x.password)).trim()
      )
    } else if (backend === 'drive') {
      const desktop = p.join(__dirname, 'assets', 'GoogleDesktop.json')
      opts.push('scope', 'drive')
      check(
        fs.existsSync(desktop),
        'Google sign-in is unavailable in this build. Existing connections are unchanged.'
      )
      {
        const { client_id, client_secret } = JSON.parse(fs.readFileSync(desktop)).installed
        opts.push('client_id', client_id, 'client_secret', client_secret)
      }
    } else if (backend === 'dropbox') opts.push('client_id', 'ze370m4twlq3qtx')
    else if (backend === 'onedrive')
      opts.push(
        'client_id',
        '60e30129-7a43-4aff-867e-de3c9f570789',
        'access_scopes',
        'Files.ReadWrite offline_access',
        'config_type',
        'onedrive'
      )
    else if (backend === 'box') {
      const service = 'https://floppy-box-auth.ox-ervice.workers.dev'
      opts.push(
        'client_id',
        '0isltk2skiuz9pjaqynxnfhfzj7zv4q9',
        'auth_url',
        service + '/authorize',
        'token_url',
        service + '/token'
      )
    } else if (backend === 'drime') {
      const workspace = String(x.workspace || '').trim()
      check(
        !workspace || /^[1-9][0-9]{0,17}$/.test(workspace),
        'Use a numeric workspace ID or leave it blank for personal storage.'
      )
      if (workspace) opts.push('workspace_id', workspace)
      if (x.clientId) {
        check(
          !x.password && /^[A-Za-z0-9_-]{3,180}$/.test(x.clientId),
          'Choose a public desktop client ID or a personal token.'
        )
        opts.push('client_id', x.clientId, 'config_is_local', 'true', 'config_auth_no_browser', 'true')
      } else {
        check(
          typeof x.password === 'string' && /^[!-~]{10,4096}$/.test(x.password),
          'Enter a Drime personal API token or desktop client ID.'
        )
        opts.push('access_token', x.password)
      }
    } else if (backend === 's3') {
      opts.push(
        'provider',
        x.url ? 'Other' : 'AWS',
        'region',
        x.region || 'us-east-1',
        'access_key_id',
        x.user,
        'secret_access_key',
        x.password
      )
      if (x.url) opts.push('endpoint', endpoint(x.url))
    } else if (backend !== 'pcloud') opts.push('scope', 'read_write')
    const direct = ['s3', 'google cloud storage'].includes(backend)
    const prefix = ['s3', 'google cloud storage'].includes(backend) ? safe(x.bucket) : ''
    const temp = fs.mkdtempSync(p.join(root, '.account-'))
    const staged = p.join(temp, 'connections.conf')
    const command = (args, options = []) => run(args, options, '', false, {}, staged)
    try {
      const expected =
        prior?.subject || db.list('uploads').find((x) => x.account === id && x.subject)?.subject
      if (prior)
        check(
          expected,
          'The original account identity is unknown. Keep this connection and add a separate account.'
        )
      if (fs.existsSync(config)) fs.copyFileSync(config, staged, fs.constants.COPYFILE_EXCL)
      if (prior) await command(['config', 'delete', id])
      await command(['config', 'create', id, backend, '--no-output', '--'], opts)
      check(
        fs.readFileSync(staged, 'utf8').includes('RCLONE_ENCRYPT_V0:'),
        'Configuration encryption unavailable.'
      )
      await run(['floppy-page', id + ':' + prefix, '--retries', '1'], [], '{}', false, {}, staged)
      let subject
      if (!direct && backend !== 'alias') {
        subject = (await command(['floppy-identity', id + ':', '--retries', '1'])).trim()
        check(
          /^[0-9a-f]{64}$/.test(subject) && (!prior || expected === subject),
          'Account identity differs. Previous credentials kept.'
        )
      }
      let detected = 'Unknown'
      if (subject) {
        detected = (await command(['floppy-owner', id + ':', '--retries', '1'])).trim()
        check(['Unknown', 'Personal', 'Work'].includes(detected), 'Account classification unavailable.')
        check(
          !accounts().some((a) => a.id !== id && a.subject === subject),
          'This account is already connected.'
        )
        if (prior?.detected === 'Work') detected = 'Work'
      }
      const fd = fs.openSync(staged, 'r+')
      try {
        fs.fsyncSync(fd)
      } finally {
        fs.closeSync(fd)
      }
      fs.renameSync(staged, config)
      catalog.purge(id)
      if (prior)
        return db.put('accounts', {
          ...db.get('accounts', id),
          subject,
          detected,
          owner: detected === 'Work' ? 'Work' : prior.owner,
          renewed: Date.now(),
          ...(backend === 'drime'
            ? { workspace: String(x.workspace || '').trim(), clientId: x.clientId || '' }
            : {}),
        })
      const local = backend === 'alias' ? fs.statSync(x.path, { bigint: true }) : null
      db.put('accounts', {
        id,
        name,
        provider,
        direct,
        detected,
        owner: detected === 'Work' ? 'Work' : 'Unassigned',
        subject,
        grant: uid(),
        ...(backend === 'drime'
          ? { workspace: String(x.workspace || '').trim(), clientId: x.clientId || '' }
          : {}),
        prefix,
        ...(local ? { path: x.path, identity: [local.dev, local.ino].join(':') } : {}),
      })
    } finally {
      fs.rmSync(temp, { recursive: true, force: true })
    }
  }
  async function upgradeProvider({ id, grant }) {
    const a = db.get('accounts', id)
    check(
      a?.direct && ['pCloud', 'Drime'].includes(a.provider) && a.grant === grant && !a.recoveryOnly && !mount,
      'Choose an existing direct connection.'
    )
    check(
      ![...db.list('uploads'), ...db.list('transfers')].some((j) => j.account === id),
      'Finish or export pending transfers before upgrading.'
    )
    const subject = (await run(['floppy-identity', id + ':', '--retries', '1'])).trim()
    const detected = (await run(['floppy-owner', id + ':', '--retries', '1'])).trim()
    await page({ id })
    check(
      /^[a-f0-9]{64}$/.test(subject) &&
        (!a.subject || a.subject === subject) &&
        ['Unknown', 'Personal', 'Work'].includes(detected) &&
        db.get('accounts', id)?.grant === grant &&
        !accounts().some((x) => x.id !== id && x.subject === subject),
      'Connection changed or already in use.'
    )
    catalog.purge(id)
    return db.put('accounts', {
      ...a,
      direct: false,
      owner: detected === 'Work' ? 'Work' : 'Unassigned',
      detected,
      subject,
      renewed: Date.now(),
    })
  }
  async function connect(trial) {
    check(!nativeRoot.enabled(), 'Switch back from Cloud Files first.')
    const items = mountable()
    check(
      !changing && items.length && !mount && !queue.busy() && !direct.downloading(),
      'Add a mountable account first.'
    )
    letter = (trial || settings().letter || 'F') + ':'
    check(!fs.existsSync(letter + '\\'), 'Drive letter in use. Choose another letter.')
    cached(cache)
    for (const a of items.filter((x) => x.path)) {
      const info = fs.statSync(ordinary(a.path), { bigint: true })
      check(
        a.identity === [info.dev, info.ino].join(':'),
        'Reconnect the original folder for ' + a.name + '.'
      )
    }
    const upstreams = items.map((x) => '"' + x.name + '=' + x.id + ':"').join(' ')
    await run(['config', 'create', 'floppy', 'combine', 'upstreams', upstreams, '--no-output'])
    fs.rmSync(live, { force: true })
    const proc = start(
      [
        'mount',
        'floppy:',
        letter,
        '--volname',
        'Floppy',
        '--vfs-cache-mode',
        settings().stream ? 'writes' : 'full',
        '--vfs-cache-max-size',
        (settings().cache || 8) + 'Gi',
        '--vfs-cache-max-age',
        '168h',
        '--vfs-cache-min-free-space',
        '1Gi',
        '--vfs-cache-poll-interval',
        '10s',
        '--vfs-write-back',
        '2s',
        '--buffer-size',
        '0',
        '--vfs-fast-fingerprint',
        '--vfs-read-chunk-size',
        '1Mi',
        '--vfs-read-chunk-size-limit',
        '1Mi',
        '--poll-interval',
        '5s',
        '--dir-cache-time',
        '10s',
      ],
      [],
      true
    )
    mountId++
    mount = proc
    proc.stdout.resume()
    proc.stderr.resume()
    proc.stdin.on('error', () => {})
    proc.on('error', () => {
      if (mount === proc) mount = null
    })
    proc.on('close', () => {
      if (mount === proc) mount = null
      notify()
    })
    for (let i = 0; i < 200 && mount; i++) {
      if (!heartbeat(live).unavailable && fs.existsSync(letter + '\\')) return
      await delay(150)
    }
    throw Error('Drive did not become ready. Check WinFsp, drive letter and account access.')
  }
  async function eject() {
    const owner = mount
    if (!owner) return
    await delay(2300)
    check(mount === owner, 'The drive stopped unexpectedly. Inspect pending saves before retrying.')
    const report = status()
    check(
      !report.unavailable && !report.pending && !report.uploading && !report.retrying,
      'Wait for pending saves and close open files before ejecting.'
    )
    mount.stdin.write('E')
    for (let i = 0; i < 100 && mount; i++) await delay(120)
    check(!mount, 'Close files in Explorer before ejecting.')
    check(
      owner.exitCode === 0,
      'Drive closed unexpectedly. Inspect the cache and pending saves before retrying.'
    )
  }
  function localAccount(a) {
    if (!a?.path) return
    const info = fs.statSync(ordinary(a.path), { bigint: true })
    check(a.identity === [info.dev, info.ino].join(':'), 'Reconnect the original local folder.')
  }
  function remote(id, path = '') {
    const a = db.get('accounts', id)
    check(!changing && a && !mount, 'Wait for exclusive account access.')
    localAccount(a)
    const parts = path ? path.split('/').map(safe) : []
    return id + ':' + [a.prefix, ...parts].filter(Boolean).join('/')
  }
  async function capacity({ id } = {}) {
    const generation = cancellations
    const snapshot = status()
    // A separate helper could rotate a token in use by the mount.
    const reserved = {}
    for (const job of db.list('uploads')) reserved[job.account] = (reserved[job.account] || 0) + job.size
    if (mount || snapshot.pending) return { ...snapshot, reserved }
    const space = {}
    const jobs = accounts().filter((a) => !a.direct && !a.path && !a.recoveryOnly && (!id || id === a.id))
    check(!checking && !changing && !login && !mount, 'Finish the active cloud operation first.')
    checking = true
    try {
      const worker = async () => {
        while (jobs.length) {
          const account = jobs.shift()
          check(generation === cancellations && !mount && !changing, 'Space check stopped.')
          try {
            const usage = JSON.parse(await run(['about', account.id + ':', '--json', '--retries', '1']))
            space[account.id] = { free: usage.free, total: usage.total, checked: Date.now() }
          } catch {
            catalog.purge(account.id)
            space[account.id] = { stale: true }
          }
        }
      }
      await Promise.all(Array.from({ length: Math.min(jobs.length, 4) }, worker))
      check(generation === cancellations, 'Space check stopped.')
    } finally {
      checking = false
    }
    return { space, reserved, pending: 0, letter: null }
  }
  const queues = new Map()
  function uploader(id) {
    check(db.get('accounts', id), 'Account unavailable.')
    if (!queues.has(id)) queues.set(id, require('./uploads')({ db, root, run, remote, notify, allowed }))
    return queues.get(id)
  }
  const queue = {
    busy: () => [...queues.values()].some((q) => q.busy()),
    cancel: () => {
      for (const q of queues.values()) q.cancel()
    },
    upload: (x, h) => uploader(x.id).upload(x, h),
    resumeUpload: (x) => uploader(db.get('uploads', x.id)?.account).resumeUpload(x),
    forgetUpload: (x) => uploader(db.get('uploads', x.id)?.account).forgetUpload(x),
  }
  const reviews = new Map()
  async function cleanup({ id, path, token }) {
    remote(id, path)
    check(!db.get('accounts', id)?.recoveryOnly, 'Account is in recovery-only mode.')
    if (['Drime', 'pCloud'].includes(db.get('accounts', id)?.provider)) {
      check(!token, 'Use the provider for this operation.')
      const entry = JSON.parse(await run(['lsjson', remote(id, path), '--stat', '--hash', '--retries', '1']))
      check(!entry.IsDir && Number.isSafeInteger(entry.Size) && entry.Size >= 0, 'The object is unavailable.')
      return {
        size: entry.Size,
        ownership:
          'Review sharing and trash in the provider app. This connection cannot conditionally delete a revision.',
      }
    }
    const approved = token && reviews.get(token)
    if (token) {
      reviews.delete(token)
      check(
        approved?.id === id &&
          approved.grant === db.get('accounts', id)?.grant &&
          approved.path === path &&
          approved.until > Date.now() &&
          approved.action,
        'Review expired.'
      )
    }
    const result = JSON.parse(
      await run(
        ['floppy-cleanup', id + ':', '--retries', '1', '--low-level-retries', '1'],
        [],
        JSON.stringify({
          Path: path,
          Action: approved?.action || 'review',
          Fingerprint: approved?.fingerprint || '',
        })
      )
    )
    if (approved) {
      db.put('activity', {
        id: uid(),
        type: approved.action === 'trash' ? 'Provider trash' : 'Permanent provider deletion',
        source: path,
        account: id,
        time: Date.now(),
        size: result.Size,
      })
      return
    }
    const key = uid()
    reviews.set(key, {
      id,
      path,
      grant: db.get('accounts', id)?.grant,
      until: Date.now() + 60000,
      action: result.Action,
      fingerprint: result.Fingerprint,
    })
    return { token: key, action: result.Action, ownership: result.Ownership, size: result.Size }
  }
  function release({ entries }) {
    const current = status()
    check(
      mount && !current.unavailable && entries.length && entries.length <= 1000,
      'Mount and refresh first.'
    )
    const selected = entries.map((e) => {
      const item = current.items.find((x) => x.name === e.name && x.metadata === e.metadata && !x.dirty)
      check(item, 'A download changed or has pending edits.')
      return { Path: item.name.split(p.sep).join('/'), Metadata: item.metadata }
    })
    const tmp = p.join(root, uid() + '.release')
    fs.writeFileSync(tmp, JSON.stringify({ Until: Math.floor(Date.now() / 1000) + 25, Entries: selected }), {
      flag: 'wx',
    })
    fs.renameSync(tmp, p.join(root, 'ReleaseDownloads'))
  }
  const nativeRoot = require('./native-roots')({
    recheck: (args) => direct.recheck(args),
    upload: queue.upload,
    resume: queue.resumeUpload,
    db,
    root,
    bin: p.join(p.dirname(bin || ''), 'floppy-cloud.exe'),
    run,
    remote,
    notify,
    checkNetwork,
  })
  const cursors = new Map()
  async function page({ id, dir = '', cursor }) {
    const account = db.get('accounts', id)
    const prior = cursor && cursors.get(cursor)
    if (cursor)
      check(
        prior &&
          prior.id === id &&
          prior.dir === dir &&
          prior.grant === account?.grant &&
          prior.until > Date.now(),
        'Folder changed. Start again.'
      )
    const source = remote(id, dir)
    let result
    try {
      result = JSON.parse(
        await run(['floppy-page', source, '--retries', '1'], [], JSON.stringify(prior?.query || {}))
      )
    } catch (e) {
      catalog.purge(id)
      throw e
    }
    check(result.Rows?.length <= 100 && db.get('accounts', id)?.grant === account.grant, 'Account changed.')
    const next = result.Next ? uid() : null
    if (next) {
      if (cursors.size >= 100) cursors.delete(cursors.keys().next().value)
      cursors.set(next, { id, dir, grant: account.grant, query: result.Next, until: Date.now() + 300000 })
    }
    return { rows: result.Rows, next }
  }
  const direct = require('./transfers')({ db, run, remote, notify, root })
  return {
    independent: true,
    reopenBrowser() {
      check(
        signIn && signIn.proc.exitCode === null && !signIn.proc.killed,
        'This sign-in has ended. Start again.'
      )
      return shell.openExternal(signIn.url)
    },
    cancelSignIn() {
      signIn?.proc.kill()
    },
    status,
    page,
    nativeRoot,
    compare: (args) => require('./remote-review').compare({ run, remote, notify }, args),
    capacity,
    stopCapacity: () => {
      if (checking) {
        cancellations++
        for (const proc of processes.values()) if (proc.quota) proc.kill()
      }
    },
    add,
    upgradeProvider,
    recoveryMode({ id, enabled, grant }) {
      check(!nativeRoot.enabled(id), 'Disconnect this Cloud Files folder first.')
      const a = db.get('accounts', id)
      check(
        a && typeof enabled === 'boolean' && a.grant === grant && !!a.recoveryOnly !== enabled,
        'Account changed. Review the account again.'
      )
      check(
        !changing &&
          !mount &&
          !processes.size &&
          !commands.size &&
          !login &&
          !queue.busy() &&
          !direct.downloading() &&
          !status().pending,
        'Eject and finish or pause outstanding work before switching modes.'
      )
      reviews.clear()
      catalog.purge(id)
      db.atomic(() => {
        db.put('accounts', { ...a, recoveryOnly: enabled })
        db.put('activity', {
          id: uid(),
          account: id,
          type: enabled ? 'Recovery only' : 'Writes enabled',
          source: a.name,
          time: Date.now(),
          size: 0,
        })
      })
      notify()
    },
    connect,
    eject,
    upload: queue.upload,
    resumeUpload: queue.resumeUpload,
    forgetUpload: queue.forgetUpload,
    cleanup,
    release,
    retry({ id }) {
      check(mount && mountable().some((a) => a.id === id))
      fs.writeFileSync(p.join(root, 'RetryAccount'), id)
      fs.writeFileSync(p.join(root, 'Refresh'), '')
    },
    ...direct,
    cancel: () => {
      cancellations++
      login?.abort()
      for (const proc of processes.values()) proc.kill()
      direct.pauseDownloads()
      queue.cancel()
      nativeRoot.cancel()
      if (mount) fs.writeFileSync(p.join(root, 'CancelListing'), '')
    },
    mounted: () => !!mount,
    mountId: () => mountId,
    mountedLetter: () => (mount ? letter : null),
    active: () =>
      nativeRoot.busy() ||
      changing ||
      !!processes.size ||
      !!commands.size ||
      !!login ||
      queue.busy() ||
      direct.downloading(),
    refresh: () => fs.writeFileSync(p.join(root, 'Refresh'), ''),
    remove: async ({ id }) => {
      check(!nativeRoot.enabled(id), 'Disconnect this Cloud Files folder first.')
      const history = db.get('nativeHistory', id)
      check(
        !history ||
          (!db.list('nativeEdits').some((x) => x.route === history.key) &&
            !db
              .list('nativeFiles')
              .some(
                (x) =>
                  x.route === history.key &&
                  !x.clean &&
                  !x.missing &&
                  !x.creating &&
                  !x.pendingAlias &&
                  !x.exported
              )),
        'Reopen Cloud Files and save or export outstanding edits before disconnecting.'
      )
      check(
        db.get('accounts', id) &&
          !changing &&
          !processes.size &&
          !commands.size &&
          !login &&
          !queue.busy() &&
          !mount &&
          !status().pending &&
          ![...db.list('uploads'), ...db.list('transfers')].some((j) => j.account === id),
        'Finish uploads and downloads and eject before disconnecting.'
      )
      await run(['config', 'delete', id])
      catalog.purge(id)
      queues.delete(id)
      db.drop('accounts', id)
    },
    expireNames: catalog.expire,
    list: catalog.list,
    indexNames: catalog.index,
    searchNames: (args) => catalog.search(args, status().denied),
    forgetNames: catalog.forget,
  }
}
module.exports = { drive, cached, heartbeat }
