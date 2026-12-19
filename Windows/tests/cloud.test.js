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
