const { spawn } = require('child_process'),
  fs = require('fs'),
  p = require('path'),
  c = require('crypto')
const { uid, ordinary, check, safe, digest, free, child, publish, stamp } = require('./files')
const delay = (ms) => new Promise((r) => setTimeout(r, ms))
const backends = {
  'Google Drive': 'drive',
  Dropbox: 'dropbox',
  OneDrive: 'onedrive',
  Box: 'box',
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
    items = []
  let bytes = 0,
    pending = 0
  if (fs.existsSync(meta))
    for (const name of fs.readdirSync(meta, { recursive: true })) {
      const path = p.join(meta, name),
        s = fs.lstatSync(path)
      if (s.isDirectory()) continue
      check(s.isFile(), 'Unexpected cache entry.')
      const { Dirty, Size, Rs } = JSON.parse(fs.readFileSync(path))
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
        items.push({ path: file, name, size: Size, dirty: Dirty })
    }
  return { bytes, pending, items: items.sort((a, b) => Number(b.dirty) - Number(a.dirty)) }
}
function drive({ root, db, safeStorage, shell, bin, notify = () => {} }) {
  const config = p.join(root, 'connections.conf'),
    cache = p.join(root, 'Cache'),
    live = p.join(root, 'Live.json'),
    key = p.join(root, 'key.bin')
  let mount, letter, active, login
  const accounts = () => db.list('accounts'),
    settings = () => db.get('settings', 'user') || {}
  function start(args, options = [], mounting = false) {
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
    if (mounting) {
      env.FLOPPY_STATUS_DIR = root
      env.FLOPPY_REMOTES = accounts()
        .filter((x) => !x.direct)
        .map((x) => x.id)
        .join(' ')
    }
    const limit = settings().speed
    return spawn(
      bin,
      [
        '--config',
        config,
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
  function run(args, opts = [], stdin = '', binary = false) {
    return new Promise((resolve, reject) => {
      const proc = start(args, opts)
      active = proc
      let data = [],
        log = '',
        opened = false
      proc.stdin.on('error', () => {})
      proc.stdin.end(stdin)
      proc.on('error', reject)
      proc.stdout.on('data', (d) => {
        if (typeof binary === 'function') binary(d)
        else data.push(d)
      })
      proc.stderr.on('data', (d) => {
        log = (log + d).slice(-4096)
        const match = log.match(/http:\/\/(?:127\.0\.0\.1|localhost):\d+\/auth\?state=[A-Za-z0-9_%=-]+/)
        if (!opened && match && args[1] === 'create') {
          opened = true
          shell.openExternal(match[0])
        }
      })
      proc.on('close', (code) => {
        active = null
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
  function status() {
    let report = {}
    if (mount && fs.existsSync(live)) report = JSON.parse(fs.readFileSync(live))
    const local = cached(cache)
    return {
      ...report,
      letter: mount ? letter : null,
      ...local,
      pending: Math.max(local.pending, report.pending || 0),
    }
  }
  async function add(x) {
    check(!mount, 'Eject the drive before changing accounts.')
    const id = 'f' + uid().replaceAll('-', '').toLowerCase(),
      provider = x.provider,
      backend = backends[provider]
    const name = safe(x.name.trim())
    check(
      backend && !/[="]/.test(name) && !accounts().some((a) => a.name.toLowerCase() === name.toLowerCase()),
      'Choose a unique account name.'
    )
    const opts = []
    if (['drive', 'dropbox', 'onedrive', 'box', 'google cloud storage'].includes(backend))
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
      if (fs.existsSync(desktop)) {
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
    } else opts.push('scope', 'read_write')
    const direct = ['s3', 'google cloud storage'].includes(backend)
    const prefix = direct ? safe(x.bucket) : ''
    try {
      await run(['config', 'create', id, backend, '--no-output', '--'], opts)
      check(
        fs.readFileSync(config, 'utf8').includes('RCLONE_ENCRYPT_V0:'),
        'Configuration encryption unavailable.'
      )
      await run(['lsf', id + ':' + prefix, '--max-depth', '1'])
      const local = backend === 'alias' ? fs.statSync(x.path, { bigint: true }) : null
      db.put('accounts', {
        id,
        name,
        provider,
        direct,
        prefix,
        ...(local ? { path: x.path, identity: [local.dev, local.ino].join(':') } : {}),
      })
    } catch (e) {
      await run(['config', 'delete', id]).catch(() => {})
      throw e
    }
  }
  async function connect() {
    const items = accounts().filter((x) => !x.direct)
    check(items.length && !mount, 'Add a mountable account first.')
    letter = (settings().letter || 'F') + ':'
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
    mount = proc
    proc.stdout.resume()
    proc.stderr.resume()
    proc.stdin.on('error', () => {})
    proc.on('error', () => {
      mount = null
    })
    proc.on('close', () => {
      mount = null
      notify()
    })
    for (let i = 0; i < 200 && mount; i++) {
      if (fs.existsSync(live) && fs.existsSync(letter + '\\')) return
      await delay(150)
    }
    throw Error('Drive did not become ready. Check WinFsp, drive letter and account access.')
  }
  async function eject() {
    if (!mount) return
    await delay(2300)
    check(
      !status().pending && fs.existsSync(live) && Date.now() - fs.statSync(live).mtimeMs < 30000,
      'Wait for pending saves and close open files before ejecting.'
    )
    mount.stdin.write('E')
    for (let i = 0; i < 100 && mount; i++) await delay(120)
    check(!mount, 'Close files in Explorer before ejecting.')
  }
  function remote(id, path = '') {
    const a = db.get('accounts', id)
    check(a && (!mount || a.direct), 'Eject before transferring directly with this account.')
    const parts = path ? path.split('/').map(safe) : []
    return id + ':' + [a.prefix, ...parts].filter(Boolean).join('/')
  }
  async function upload({ id, path, dir }) {
    const name = uid() + p.extname(path),
      dest = remote(id, [dir, name].filter(Boolean).join('/')),
      before = stamp(path)
    const tmp = p.join(root, uid() + '.part')
    try {
      await run(['copyto', path, dest, '--immutable'])
      await run(['copyto', dest, tmp])
      check(digest(path) === digest(tmp) && stamp(path) === before, 'Remote verification failed.')
      return name
    } finally {
      fs.rmSync(tmp, { force: true })
    }
  }
  const direct = require('./transfers')({ db, run, remote, notify })
  return {
    status,
    add,
    connect,
    eject,
    upload,
    ...direct,
    cancel: () => {
      login?.abort()
      active?.kill()
    },
    mounted: () => !!mount,
    active: () => !!active || !!login,
    refresh: () => fs.writeFileSync(p.join(root, 'Refresh'), ''),
    remove: async ({ id }) => {
      check(
        !mount && !status().pending && !db.list('transfers').some((j) => j.account === id),
        'Finish uploads and downloads and eject before disconnecting.'
      )
      await run(['config', 'delete', id])
      db.drop('accounts', id)
    },
    list: async ({ id, dir }) => JSON.parse(await run(['lsjson', remote(id, dir)])),
  }
}
module.exports = { drive, cached }
