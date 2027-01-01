// Only the main process selects a release, verifies the signature and starts Setup.
// Renderer requests never supply a URL, a path or an executable argument.
const crypto = require('node:crypto')
const fs = require('node:fs')
const path = require('node:path')
const { spawn } = require('node:child_process')
const { Readable, Transform } = require('node:stream')
const { pipeline } = require('node:stream/promises')
const { setTimeout: delay } = require('node:timers/promises')
const repo = 'samsaturn007-git/Floppy'
const asset = 'Floppy-Setup-x64.exe'
const manifest = 'Floppy-Update.json'
const catalog = 'https://api.github.com/repos/' + repo + '/releases?per_page=50'
const download = (tag, name) => 'https://github.com/' + repo + '/releases/download/' + tag + '/' + name

function version(tag) {
  const match = /^v(\d{1,5})\.(\d{1,5})\.(\d{1,5})-windows(?:-rc\.([1-9]\d{0,4}))?$/.exec(tag)
  return match ? match.slice(1).map((x) => (x === undefined ? 100000 : Number(x))) : null
}
function compare(a, b) {
  for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return a[i] - b[i]
  return 0
}
function select(releases, current) {
  const local = version(current)
  if (!local || !Array.isArray(releases)) throw Error('Invalid release list.')
  return releases
    .filter((r) => {
      const next = version(r.tag_name)
      return (
        !r.draft &&
        next &&
        compare(next, local) > 0 &&
        [manifest, asset].every((name) => r.assets?.some((a) => a.name === name && a.state === 'uploaded'))
      )
    })
    .sort((a, b) => compare(version(b.tag_name), version(a.tag_name)))[0]
}
function validate(envelope, release, publicKey, installed) {
  const data = Buffer.from(envelope.payload, 'base64')
  const signature = Buffer.from(envelope.signature, 'base64')
  if (!crypto.verify(null, data, publicKey, signature)) throw Error('Update signature did not match Floppy.')
  const item = JSON.parse(data)
  const tuple = version(item.tag)
  if (
    !tuple ||
    item.platform !== 'windows' ||
    item.tag !== release.tag_name ||
    item.asset !== asset ||
    !/^\d+\.\d+\.\d+\.\d+$/.test(item.build) ||
    !item.build.startsWith(tuple.slice(0, 3).join('.') + '.') ||
    compare(item.build.split('.').map(Number), installed.split('.').map(Number)) <= 0 ||
    !Number.isSafeInteger(item.bytes) ||
    item.bytes < 1 ||
    item.bytes > 1024 ** 3 ||
    !/^[0-9a-f]{64}$/.test(item.sha256) ||
    release.assets.find((a) => a.name === asset)?.size !== item.bytes
  )
    throw Error('Unexpected Windows update. The current app will stay in place.')
  return item
}
async function request(url, timeout) {
  const response = await fetch(url, {
    headers: { 'User-Agent': 'Floppy-Updates' },
    signal: AbortSignal.timeout(timeout),
  })
  if (!response.ok || !response.body || new URL(response.url).protocol !== 'https:')
    throw Error('GitHub could not provide this update. Try again later.')
  return Readable.fromWeb(response.body)
}
async function json(url, limit) {
  const chunks = []
  let total = 0
  for await (const chunk of await request(url, 60000)) {
    if ((total += chunk.length) > limit) throw Error('Unexpected update response size.')
    chunks.push(chunk)
  }
  return JSON.parse(Buffer.concat(chunks).toString())
}
async function latest(pkg, key, get = json) {
  const current = 'v' + pkg.version.replace(/(-rc\.\d+)?$/, '-windows$1')
  const release = select(await get(catalog, 4 * 1024 ** 2), current)
  if (!release) return null
  const envelope = await get(download(release.tag_name, manifest), 8192)
  return validate(envelope, release, key, pkg.windowsVersion)
}
async function save(stream, item, directory, progress) {
  const file = path.join(directory, asset)
  const hash = crypto.createHash('sha256')
  let count = 0,
    last = -1
  const meter = new Transform({
    transform(chunk, _, cb) {
      count += chunk.length
      if (count > item.bytes) return cb(Error('Download exceeds the signed size.'))
      hash.update(chunk)
      const pct = Math.floor((100 * count) / item.bytes)
      if (pct !== last) progress((last = pct))
      cb(null, chunk)
    },
  })
  try {
    await pipeline(stream, meter, fs.createWriteStream(file, { flags: 'wx', mode: 0o600 }))
    if (count !== item.bytes || hash.digest('hex') !== item.sha256)
      throw Error('Incomplete or altered installer. The current app will stay in place.')
    return file
  } catch (e) {
    if (e.code !== 'EEXIST') await fs.promises.unlink(file).catch(() => {})
    throw e
  }
}
async function startInstaller(file, item) {
  const digest = crypto.createHash('sha256')
  for await (const chunk of fs.createReadStream(file)) digest.update(chunk)
  if (digest.digest('hex') !== item.sha256) throw Error('The installer changed. Please download it again.')
  const child = spawn(file, ['--update', String(process.pid)], {
    detached: true,
    stdio: 'ignore',
    cwd: path.dirname(file),
  })
  let failure
  child.on('error', (e) => {
    failure = e
  })
  // Setup must open the handle to this process before Electron exits.
  for (let n = 0; n < 300; n++) {
    if (failure || child.exitCode !== null) throw failure || Error('Setup could not start.')
    if (fs.existsSync(path.join(path.dirname(file), 'ready'))) {
      child.unref()
      return
    }
    await delay(100)
  }
  child.kill()
  throw Error('Setup did not respond. Try again.')
}
function controller({ app, dialog, Notification, db, settings, notify, show, window, blocked }) {
  const pkg = require('../package.json')
  const enabled = process.platform === 'win32' && app.isPackaged
  let candidate,
    active = false,
    staged = null,
    lastNotice,
    notice
  let status = { label: '', busy: false }
  const refresh = (label) => {
    status = { label, busy: active, available: !!candidate }
    notify({ release: status })
  }
  async function check(manual = false) {
    if (active || (!manual && settings().automaticUpdates === false)) return
    if (!enabled) {
      if (manual) throw Error('Updates are available in the packaged Windows app.')
      return
    }
    active = true
    if (manual) refresh('Checking for updates…')
    try {
      const x = Buffer.from(
        fs.readFileSync(path.join(__dirname, 'assets', 'UpdateKey.txt'), 'utf8').trim(),
        'base64'
      ).toString('base64url')
      const key = crypto.createPublicKey({ format: 'jwk', key: { kty: 'OKP', crv: 'Ed25519', x } })
      candidate = await latest(pkg, key)
    } catch (err) {
      active = false
      refresh(candidate ? 'Update available' : '')
      if (manual) throw err
      return
    }
    active = false
    refresh(candidate ? 'Update available' : '')
    if (manual) {
      if (candidate) return review()
      return dialog.showMessageBox(window(), {
        message: 'Floppy is up to date',
        detail: 'Installed version ' + pkg.version,
      })
    }
    if (
      !candidate ||
      settings().automaticUpdates === false ||
      lastNotice === candidate.tag ||
      db.get('updates', 'notice')?.tag === candidate.tag
    )
      return
    lastNotice = candidate.tag
    db.put('updates', { id: 'notice', tag: lastNotice })
    if (Notification.isSupported()) {
      notice = new Notification({
        title: 'Floppy update available',
        body: candidate.tag + ' is ready. Click to review and install.',
      })
      notice.on('click', () => {
        show()
        review().catch((e) => notify({ error: e.message }))
      })
      notice.show()
    }
  }
  async function review() {
    if (active) return
    if (!candidate) return check(true)
    active = true
    const item = candidate
    try {
      const installed = path.join(process.env.LOCALAPPDATA, 'Programs', 'Floppy', 'Floppy.exe')
      const portable = installed.toLowerCase() !== process.execPath.toLowerCase()
      const result = await dialog.showMessageBox(window(), {
        type: 'info',
        message: 'Update Floppy for Windows?',
        detail:
          item.tag +
          ' · ' +
          Math.ceil(item.bytes / 1e6) +
          ' MB\n\nFloppy will verify the download, close and restart. ' +
          (portable
            ? 'Setup will install or update the per-user copy and leave this portable folder intact. '
            : '') +
          'The previous installed version is kept for rollback. Finish any transfers first.',
        buttons: ['Update and restart', 'Later'],
        defaultId: 0,
        cancelId: 1,
      })
      if (result.response !== 0) return
      if (blocked()) throw Error('Finish active scans and transfers before updating.')
      refresh('Downloading…')
      const directory = fs.mkdtempSync(path.join(app.getPath('temp'), 'Floppy-Update-'))
      const file = await save(await request(download(item.tag, asset), 1800000), item, directory, (pct) =>
        refresh('Updating · ' + pct + '%')
      )
      if (blocked()) throw Error('Finish active work and try again.')
      staged = { file, item }
      refresh('Restarting…')
      app.quit()
    } finally {
      if (!staged) {
        active = false
        refresh(candidate ? 'Update available' : '')
      }
    }
  }
  return {
    start() {
      if (!enabled) return
      const run = () => check().catch(() => {})
      setTimeout(run, 12000).unref()
      setInterval(run, 6 * 3600000).unref()
    },
    status: () => status,
    check,
    review,
    pending: () => !!staged,
    cancel() {
      if (staged) {
        staged = null
        active = false
        refresh('Update available')
      }
    },
    async launch() {
      if (staged) await startInstaller(staged.file, staged.item)
    },
  }
}
module.exports = { controller, select, latest, validate, save }
