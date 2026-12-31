const { drive, cached } = require('../app/cloud'),
  test = require('node:test'),
  assert = require('node:assert/strict'),
  os = require('os'),
  fs = require('fs'),
  p = require('path')
test('sparse cache files never appear as recoverable', (t) => {
  const root = fs.mkdtempSync(p.join(os.tmpdir(), 'floppy-cache-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  for (const k of ['vfsMeta', 'vfs']) fs.mkdirSync(p.join(root, k, 'floppy'), { recursive: true })
  fs.writeFileSync(p.join(root, 'vfs', 'floppy', 'pending'), 'hello')
  const record = p.join(root, 'vfsMeta', 'floppy', 'pending')
  fs.writeFileSync(record, JSON.stringify({ Dirty: true, Size: 5, Rs: [{ Pos: 0, Size: 2 }] }))
  assert.equal(cached(root).pending, 1)
  assert.equal(cached(root).items.length, 0)
  fs.writeFileSync(record, JSON.stringify({ Dirty: true, Size: 5, Rs: [{ Pos: 0, Size: 5 }] }))
  assert.equal(cached(root).items[0].dirty, true)
})
const bin = p.resolve(process.platform === 'win32' ? 'build/floppy-drive.exe' : 'build/test-drive')
test(
  'pinned helper with encrypted config, alias, readback and disconnect',
  { skip: !fs.existsSync(bin) },
  async (t) => {
    const root = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-alias-'))
    const path = root + '-drive'
    fs.mkdirSync(path)
    const db = require('../app/state')(root)
    t.after(() => {
      db.close()
      for (const f of [root, path]) fs.rmSync(f, { recursive: true, force: true })
    })
    const safeStorage = {
      isEncryptionAvailable: () => true,
      encryptString: (s) => Buffer.from(s),
      decryptString: (b) => b.toString(),
    }
    const d = drive({ root, bin, db, safeStorage })
    await d.add({ name: 'Example Account', provider: 'Local folder', path })
    const id = db.list('accounts')[0].id,
      source = p.join(root, 'test.txt')
    fs.writeFileSync(source, 'test data')
    const name = await d.upload({ id, path: source })
    assert.equal((await d.list({ id }))[0].Name, name)
    assert.equal(fs.readFileSync(await d.download({ id, path: name, folder: root }), 'utf8'), 'test data')
    assert.deepEqual((await d.capacity()).space, {})
    // Exercise the real quota command against the isolated local backend.
    // The alias is hidden from the production selector, so use a fixture row.
    const alias = db.get('accounts', id)
    assert.throws(() => d.recoveryMode({ id, enabled: true, grant: 'invalid' }), /changed/)
    d.recoveryMode({ id, enabled: true, grant: alias.grant })
    assert(db.get('accounts', id).recoveryOnly)
    assert.throws(() => d.upload({ id, path: source }), /recovery-only/)
    await assert.rejects(d.cleanup({ id, path: name }), /recovery-only/)
    await assert.rejects(d.connect(), /mountable/)
    assert.equal(db.list('uploads').length, 0)
    assert.equal(fs.readFileSync(await d.download({ id, path: name, folder: root }), 'utf8'), 'test data')
    d.recoveryMode({ id, enabled: false, grant: alias.grant })
    assert(!db.get('accounts', id).recoveryOnly)
    db.put('accounts', { id, name: 'Fixture', provider: 'Fixture' })
    const quota = await d.capacity({ id })
    assert.ok(Number.isSafeInteger(quota.space[id].free))
    const checking = d.capacity()
    d.stopCapacity()
    await assert.rejects(checking, /Space check stopped/)
    assert.equal(d.active(), false)
    db.put('accounts', alias)
    await assert.rejects(d.upload({ id, path: source }, 'incorrect-digest'), /verification failed/)
    assert.equal(fs.readFileSync(source, 'utf8'), 'test data')
    await d.remove({ id })
    assert.equal(db.list('accounts').length, 0)
  }
)
test('pause, resume, remote version change and partial tampering', async (t) => {
  const root = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-resume-'))
  const db = require('../app/state')(root)
  t.after(() => {
    db.close()
    fs.rmSync(root, { recursive: true, force: true })
  })
  const file = require('crypto').randomBytes(9 * 1024 * 1024)
  let fail = true,
    version = 'One'
  async function run(args, opts, stdin, raw) {
    if (args[0] === 'lsjson') return JSON.stringify({ Size: file.length, ID: version })
    if (typeof raw === 'function') {
      raw(file)
      return
    }
    const offset = Number(args[3])
    if (offset && fail) throw Error('Paused')
    return file.subarray(offset, offset + Number(args[5]))
  }
  const manager = require('../app/transfers')({ run, db, remote: () => '', notify: () => {} })
  const work = { path: 'example.dat', id: 'remote', folder: root }
  await assert.rejects(manager.download(work), /Paused/)
  const j = db.list('transfers')[0]
  assert.equal(j.offset, 8 * 1024 * 1024)
  version = 'Two'
  await assert.rejects(manager.resume(j), /Remote version/)
  version = 'One'
  fail = false
  const fd = fs.openSync(j.tmp, 'r+'),
    b = Buffer.from([file[0] ^ 255])
  fs.writeSync(fd, b)
  fs.closeSync(fd)
  await assert.rejects(manager.resume(j), /contents changed/)
  fs.writeFileSync(j.tmp, file.subarray(0, j.offset))
  assert.deepEqual(fs.readFileSync(await manager.resume(j)), file)
  assert.equal(db.list('transfers').length, 0)
})
test('Nextcloud login rejects cross-origin callbacks and limits the endpoint to the user', async () => {
  const authorize = require('../app/nextcloud'),
    base = 'https://example.invalid/office/',
    signal = new AbortController().signal
  let endpoint = base + 'poll',
    browser
  const http = async (url) =>
    new Response(
      JSON.stringify(
        url.href === endpoint
          ? { loginName: 'A B', server: base, appPassword: 'test-only' }
          : { login: base + 'approve', poll: { endpoint, token: 'token' } }
      )
    )
  const grant = await authorize(base + 'apps/files', (url) => (browser = url), signal, http)
  assert.equal(browser, base + 'approve')
  assert.equal(grant.url, base + 'remote.php/dav/files/A%20B/')
  endpoint = 'https://other.invalid/poll'
  await assert.rejects(
    authorize(base, () => {}, signal, http),
    /HTTPS address/
  )
})
test('unavailable drive reports never authorize a safe eject or advertise capacity', (t) => {
  const { heartbeat } = require('../app/cloud')
  const root = fs.mkdtempSync(p.join(os.tmpdir(), 'floppy-report-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  const report = p.join(root, 'Live.json')
  const busy = { pending: 2, uploading: 1, retrying: 1, space: { a: { free: 5e9 } } }
  assert.ok(heartbeat(report).unavailable)
  for (const invalid of [
    '{',
    'null',
    '{}',
    '{"pending":0,"space":{"a":{"free":123}}}',
    JSON.stringify({ ...busy, pending: -1 }),
  ]) {
    fs.writeFileSync(report, invalid)
    assert.deepEqual(heartbeat(report), { unavailable: true })
  }
  fs.writeFileSync(report, JSON.stringify(busy))
  assert.deepEqual(heartbeat(report), busy)
  const now = fs.statSync(report).mtimeMs
  for (const offset of [-31e3, 31e3]) assert.deepEqual(heartbeat(report, now + offset), { unavailable: true })
})
