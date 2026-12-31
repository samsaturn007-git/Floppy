const test = require('node:test'),
  assert = require('node:assert/strict'),
  p = require('node:path'),
  fs = require('node:fs'),
  os = require('node:os'),
  c = require('node:crypto')
const { info, digest } = require('../app/files')
function fixture(t) {
  const base = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy5-')),
    root = p.join(base, 'profile')
  const state = require('../app/state')
  const db = state(root)
  t.after(() => {
    db.close()
    fs.rmSync(base, { recursive: true, force: true })
  })
  return { db, root, base }
}
test('W1 · keeper moves follow the same disk, identity and hash only', (t) => {
  const { db, root, base } = fixture(t)
  const path = p.join(base, 'a.txt'),
    next = p.join(base, 'b.txt')
  fs.writeFileSync(path, 'one')
  const identity = info(path).identity,
    hash = digest(path)
  const { reconcile } = require('../app/search-index')
  db.put('keepers', { id: hash, hash, identity, path, volume: 'different' })
  fs.renameSync(path, next)
  reconcile(db, root, [info(next)], () => {})
  assert.equal(db.get('keepers', hash).path, path)
  db.put('keepers', { id: hash, hash, identity, path, volume: require('../app/native').volume(next) })
  reconcile(db, root, [info(next)], () => {})
  assert.equal(db.get('keepers', hash).path, next)
  fs.writeFileSync(next, 'two')
  const moved = info(next)
  reconcile(db, root, [moved], () => {})
  assert.equal(db.get('keepers', hash).identity, identity)
})
test('W5 · saved search survives reopen, protects text, skips changed, excluded and unavailable files', (t) => {
  const { db, root, base } = fixture(t),
    path = p.join(base, 'example.txt'),
    key = c.randomBytes(32)
  fs.writeFileSync(path, 'receipt')
  const index = require('../app/search-index').index(db, root)
  index.save([info(path)], ['invoice-205'], ['source.example'], key)
  assert(!JSON.stringify(db.list('ocr')).includes('invoice-205'))
  const second = require('../app/state')(root)
  try {
    const reopened = require('../app/search-index').index(second, root)
    assert.equal(reopened.search('invoice-205 from source.example', key).count, 1)
    assert.equal(reopened.search('invoice-205', c.randomBytes(32)).count, 0)
    db.put('settings', { id: 'user', exclude: [base] })
    assert.equal(reopened.search('invoice-205', key).count, 0)
    db.drop('settings', 'user')
    fs.writeFileSync(path, 'another')
    assert.equal(reopened.search('invoice-205', key).count, 0)
    reopened.attach([info(path)], key)
    assert.equal(db.list('ocr').length, 0)
  } finally {
    second.close()
  }
})
test('W3 · direct access serializes, restores clean mounts on failure and refuses changed grants', async (t) => {
  const { db } = fixture(t)
  const log = []
  let letter = 'F:'
  const drive = {
    mountedLetter: () => letter,
    mounted: () => !!letter,
    status: () => ({ pending: 0 }),
    eject: async () => {
      log.push('pause')
      letter = null
    },
    connect: async (x) => {
      letter = x + ':'
      log.push('resume')
    },
  }
  const a = require('../app/access')({ db, drive, notify() {} })
  db.put('accounts', { id: 'a', grant: 'A' })
  const first = a.withDrive(async () => {
    log.push('first')
    await new Promise((r) => setTimeout(r, 5))
    db.put('accounts', { id: 'a', grant: 'B' })
    throw Error('offline')
  })
  const second = a.withDrive(() => log.push('not authorized'), { id: 'a' })
  await assert.rejects(first, /offline/)
  await assert.rejects(second, /changed/)
  assert.deepEqual(log, ['pause', 'first', 'resume'])
  assert(!a.busy())
  drive.eject = async () => {
    throw Error('unsaved')
  }
  await assert.rejects(
    a.withDrive(() => assert.fail()),
    /unsaved/
  )
})
test('W4 · native route binds revisions, rejects stale releases and dirty edits, preserves rollback mapping', async (t) => {
  const { db, root } = fixture(t)
  const a = { id: 'a', grant: 'g', subject: 'f'.repeat(64) }
  db.put('accounts', a)
  let reader,
    pinned = false,
    clean = true,
    bytes = 0,
    version = 'c'.repeat(64),
    stops = 0
  const manager = require('../app/cloud-root')({
    db,
    root,
    notify() {},
    remote() {},
    run: async (_args, _options, input, binary) => {
      const q = JSON.parse(input)
      assert.equal(q.Subject, a.subject)
      if (binary) {
        assert.equal(q.Version, version)
        return Buffer.from('hello').subarray(q.Offset, q.Offset + q.Length)
      }
      return JSON.stringify({ version, size: 5, ...(q.Digest ? { digest: c.hash('sha256', 'hello') } : {}) })
    },
    start(bin, r, create, fetch) {
      reader = fetch
      return {
        ready: Promise.resolve('15'),
        command: async (op) => {
          if (op === 'pin') {
            pinned = true
            bytes = 5
          }
          if (op === 'unpin') pinned = false
          return { clean, pinned, fileId: '42', bytes }
        },
        stop: async () => {
          stops++
        },
      }
    },
  })
  const action = (op, args = {}) => manager.action({ op, id: a.id, grant: a.grant, ...args })
  await action('enable')
  const entry = await action('add', { path: 'Folder/Report.pdf' })
  assert.equal((await reader(entry.id, 1, 3)).toString(), 'ell')
  await assert.rejects(reader(entry.id, 3, 7))
  await assert.rejects(action('add', { path: 'Other/Report.pdf' }), /Name already/)
  bytes = 2
  await assert.rejects(action('release', { file: entry.id }), /fully downloaded/)
  assert((await action('pin', { file: entry.id })).pinVerified)
  await assert.rejects(action('release', { file: entry.id }), /Unpin/)
  await action('unpin', { file: entry.id })
  version = 'd'.repeat(64)
  await assert.rejects(action('release', { file: entry.id }), /version changed/)
  clean = false
  await assert.rejects(action('release', { file: entry.id }), /local changes/)
  await action('rollback')
  assert(!manager.enabled())
  assert.equal(stops, 1)
  assert.equal(db.get('nativeHistory', 'a').key, entry.route)
  await assert.rejects(reader(entry.id, 0, 1))
})
const bin = p.resolve(process.platform === 'win32' ? 'build/floppy-drive.exe' : 'build/test-drive')
test(
  'W4 · real helper returns a bounded first page, binds continuation and detects changed prefix',
  { skip: !fs.existsSync(bin) },
  async (t) => {
    const { db, root, base } = fixture(t),
      path = p.join(base, 'cloud')
    fs.mkdirSync(path)
    const safeStorage = {
      isEncryptionAvailable: () => true,
      encryptString: (x) => Buffer.from(x),
      decryptString: (x) => x.toString(),
    }
    const drive = require('../app/cloud').drive({ root, db, bin, safeStorage })
    for (let i = 0; i < 155; i++) fs.writeFileSync(p.join(path, String(i) + '.txt'), 'bytes')
    await drive.add({ provider: 'Local folder', name: 'Pages', path })
    const { id } = db.list('accounts')[0]
    const one = await drive.page({ id })
    assert.equal(one.rows.length, 100)
    const two = await drive.page({ id, cursor: one.next })
    assert.equal(two.rows.length, 55)
    assert.equal(two.next, null)
    assert.equal(new Set([...one.rows, ...two.rows].map((x) => x.Name)).size, 155)
    await assert.rejects(drive.page({ id, cursor: one.next, dir: 'wrong' }), /changed/)
    fs.writeFileSync(p.join(path, one.rows[0].Name), 'new length')
    await assert.rejects(drive.page({ id, cursor: one.next }))
  }
)
test('W6 · ordered PDF ranges publish checked copies and invalid ranges never create partial results', async (t) => {
  const { root, base } = fixture(t),
    path = p.join(base, 'input.pdf')
  const { PDFDocument } = require('../app/assets/studio.cjs').pdf,
    doc = await PDFDocument.create()
  for (let i = 1; i <= 4; i++) doc.addPage([i * 100, 250])
  fs.writeFileSync(path, await doc.save())
  const original = digest(path)
  const split = (pages) =>
    require('../app/studio').processJob({
      root,
      items: [info(path)],
      folder: base,
      options: { mode: 'Split PDF', pages },
    })
  await assert.rejects(split('1,6'), /valid ranges/)
  assert.equal(fs.readdirSync(base).length, 2)
  const rows = await split('3-4,1-2')
  assert.equal(rows.length, 2)
  assert.equal((await PDFDocument.load(fs.readFileSync(rows[0].target))).getPage(0).getWidth(), 300)
  assert.equal(digest(rows[1].target), rows[1].hash)
  assert.equal(digest(path), original)
})
test('W6 · structured sheets, new script fonts and service templates render offline', async (t) => {
  const { base } = fixture(t)
  const { documentJob } = require('../app/studio'),
    { zipSync } = require('../app/assets/documents.cjs')
  const file = p.join(base, 'sheet.xlsx')
  const sheet = Buffer.from(
    '<worksheet><row><c r="A1"><v>12</v></c><c r="C1"><v>33</v></c></row></worksheet>'
  )
  fs.writeFileSync(file, zipSync({ 'xl/worksheets/sheet1.xml': sheet, 'xl/worksheets/sheet2.xml': sheet }))
  assert.equal((await documentJob([info(file)], { mode: 'Create PDF' }, () => {})).pages, 2)
  for (const layout of ['Receipt', 'Services', 'Estimate']) {
    const pdf = await documentJob(
      [],
      {
        mode: 'Invoice',
        layout,
        amount: 12,
        tax: 5,
        currency: 'USD',
        seller: 'বাংলা தமிழ்',
        buyer: 'తెలుగు ગુજરાતી',
        description: 'ภาษาไทย',
        number: '01',
        date: '2026',
      },
      () => {}
    )
    assert.equal(pdf.pages, 1)
  }
})
test('W6 · edge segmentation separates a central subject from two colors', () => {
  const data = Buffer.alloc(24 * 24 * 4, 255)
  for (let i = 0; i < 576; i++) {
    const x = i % 24,
      y = Math.floor(i / 24)
    if (x < 12) data[4 * i] = 80
    if (x > 6 && x < 16 && y > 6 && y < 16) data.fill(0, 4 * i, 4 * i + 3)
  }
  require('../app/retouch').segmentSubject({ data, width: 24, height: 24 })
  assert.equal(data[3], 0)
  assert.equal(data.at(-1), 0)
  assert.equal(data[4 * (12 * 24 + 12) + 3], 255)
})
test('W7 · scoped package inventory and project usage skip excluded and linked directories', (t) => {
  const { base, db } = fixture(t),
    care = require('../app/care')
  const source = p.join(base, 'scoop', 'apps')
  for (const name of ['one', 'two']) fs.mkdirSync(p.join(source, name), { recursive: true })
  db.put('settings', { id: 'user', exclude: [p.join(source, 'two')] })
  assert.deepEqual(care.packages(db, base, base, base), [{ manager: 'Scoop', name: 'one' }])
  fs.mkdirSync(p.join(base, 'dist'))
  fs.writeFileSync(p.join(base, 'dist', 'a.txt'), 'usage')
  assert.equal(care.projectStorage(base, db, () => {})[0].name, 'dist')
})
test('W8 · forget removes queued clipboard entries and protected links never enter history', () => {
  const h = require('../app/privacy').history()
  h.set(true)
  h.record('https://user:private@example.invalid/')
  h.record('Task title')
  assert.equal(h.list().items.length, 1)
  const { id } = h.list().items[0]
  h.act('queue', id)
  h.act('forget', id)
  assert.equal(h.list().queue.length, 0)
  assert.throws(() => h.act('copy', id, () => assert.fail()))
})
test('W8 · requesting older headers uses a bounded second page with no message bodies', async () => {
  const client = new (require('node:events').EventEmitter)()
  Object.assign(client, {
    capabilities: new Set(),
    list: async () => [],
    connect: async () => {},
    close() {},
    mailboxOpen: async () => ({ uidValidity: 3, exists: 205 }),
    fetchAll: async (range, fields, options) => {
      assert(!fields.source && !fields.bodyParts)
      if (options?.uid) {
        assert.deepEqual(range, [6])
        return [{ uid: 6, seq: 6 }]
      }
      const [start, end] = range.split(':').map(Number)
      assert(end - start < 200)
      return Array.from({ length: end - start + 1 }, (_, i) => ({
        uid: start + i,
        size: 80,
        internalDate: new Date(),
      }))
    },
  })
  const box = require('../app/inbox')(() => client)
  const s = await box.request({
    action: 'connect',
    host: 'example.invalid',
    password: 'test',
    user: 'fixture',
  })
  assert.equal(s.rows.length, 200)
  const page = await box.request({ action: 'older', token: s.token })
  assert.equal(page.rows.length, 205)
  assert(!page.more)
  await assert.rejects(box.request({ action: 'older', token: s.token }))
  box.clear()
})
test('W9 · activation is off by default and binds signed receipts to installation, action and freshness', async (t) => {
  const { db } = fixture(t),
    activation = require('../app/activation')
  const { publicKey, privateKey } = c.generateKeyPairSync('ed25519')
  assert.deepEqual(await activation({ db })(), { available: false })
  let wrong = false
  const broker = activation({
    db,
    safeStorage: {
      encryptString: (x) => Buffer.from(x),
      decryptString: (x) => x.toString(),
      isEncryptionAvailable: () => true,
    },
    config: { publicKey, endpoint: 'https://example.invalid/lease' },
    http: async (_url, opts) => {
      const { action, nonce, device, product } = JSON.parse(opts.body)
      const payload = JSON.stringify({
        nonce,
        device: wrong ? 'other' : device,
        product,
        issued: Date.now(),
        until: Date.now() + 5000,
        state: action === 'release' ? 'released' : 'active',
      })
      const signature = c.sign(null, Buffer.from(payload), privateKey).toString('base64')
      return Response.json({ payload, signature, refresh: 'temporary-fixture-token' })
    },
  })
  assert((await broker({ action: 'activate', code: 'example-test-code' })).active)
  assert(!JSON.stringify(db.list('entitlements')).includes('example-test-code'))
  wrong = true
  await assert.rejects(broker({ action: 'release' }), /lease/)
  assert((await broker()).active)
  wrong = false
  assert((await broker({ action: 'renew' })).active)
  assert(!(await broker({ action: 'release' })).active)
})
test('W2 · delayed direct commits are reconciled by readback without repeating a create', async (t) => {
  const { db, root, base } = fixture(t)
  const path = p.join(base, 'source.txt')
  fs.writeFileSync(path, 'abc')
  const account = { id: 'a', grant: 'grant', provider: 'S3', direct: true }
  db.put('accounts', account)
  const { shouldRetry } = require('../app/storage')
  let creates = 0
  const queue = require('../app/uploads')({
    db,
    root,
    notify() {},
    remote: (id, name) => id + ':' + name,
    run: async (args, opts, input, stream) => {
      if (args[0] === 'copyto') {
        creates++
        throw Error('Cloud operation failed.')
      }
      if (args[0] === 'lsjson') return JSON.stringify({ ID: 'saved', Size: 3 })
      if (args[0] === 'cat') return stream(Buffer.from('abc'))
      assert.fail()
    },
  })
  await assert.rejects(queue.upload({ id: 'a', path }))
  const [job] = db.list('uploads')
  assert(job.reconcileAt > Date.now())
  assert(!shouldRetry(job, account))
  assert(shouldRetry(job, account, job.reconcileAt))
  for (const override of [{ grant: 'other' }, { recoveryOnly: true }])
    assert(!shouldRetry(job, { ...account, ...override }, job.reconcileAt))
  await queue.resumeUpload(job)
  assert.equal(creates, 1)
  assert.equal(db.get('activity', job.id).hash, digest(path))
})
test('W2 · expired provider session reuses the binding and respects a server retry deadline', async (t) => {
  const { db, root, base } = fixture(t)
  const path = p.join(base, 'once.txt')
  fs.writeFileSync(path, 'one')
  db.put('accounts', { id: 'a', grant: 'test', provider: 'OneDrive' })
  let original
  const queue = require('../app/uploads')({
    db,
    root,
    notify() {},
    remote: (id, name) => id + ':' + name,
    run: async (args, opts, input, stream, env) => {
      if (args[0] === 'floppy-identity') return 'd'.repeat(64)
      if (args[0] === 'floppy-upload') {
        if (!original) {
          original = env.FLOPPY_UPLOAD_BINDING
          fs.writeFileSync(p.join(env.FLOPPY_TRANSFER_REPLY, 'reply.json'), JSON.stringify({ status: 410 }))
          throw Error('Expired')
        }
        assert.equal(original, env.FLOPPY_UPLOAD_BINDING)
        return
      }
      if (args[0] === 'lsjson') return JSON.stringify({ ID: 'stored', Size: 3 })
      if (args[0] === 'cat') return stream(Buffer.from('one'))
      assert.fail()
    },
  })
  await assert.rejects(queue.upload({ id: 'a', path }))
  const [job] = db.list('uploads')
  assert.equal(job.phase, 'Waiting')
  await assert.rejects(queue.resumeUpload(job), /pause/)
  db.put('uploads', { ...job, until: Date.now() - 1 })
  await queue.resumeUpload(job)
  assert.equal(db.get('activity', job.id).hash, digest(path))
})
test('W3 · a managed account is never a personal placement target', () => {
  const a = { id: 'account', detected: 'Work', owner: 'Personal' }
  const report = { space: { account: { free: 12e9, checked: Date.now() } } }
  assert.equal(require('../app/space-plan').rank([a], 4, report)[0].fits, false)
})
test('W4 · migration checks the account, upload digest and stable revision before creating and reopening a placeholder', async (t) => {
  const { db, root } = fixture(t)
  const a = { id: 'm', grant: 'g', subject: 's'.repeat(64) }
  db.put('accounts', a)
  const receipt = {
    id: 'u',
    type: 'Verified upload',
    grant: a.grant,
    subject: a.subject,
    account: a.id,
    hash: 'a'.repeat(64),
    remote: 'Floppy Archive/document.txt',
    version: 'upload',
    size: 99,
  }
  db.put('activity', receipt)
  let version = '1'.repeat(64),
    fail = true,
    race = false
  const actions = []
  const service = require('../app/cloud-root')({
    db,
    root,
    notify() {},
    remote() {},
    run: async () => JSON.stringify({ version, size: 99 }),
    recheck: async ({ id }) => {
      assert.equal(id, receipt.id)
      if (fail) throw Error('Readback mismatch')
      if (race) version = '2'.repeat(64)
    },
    start: () => ({
      ready: Promise.resolve('15'),
      command: async (op, x) => {
        actions.push(op)
        assert.equal(x.name, 'document.txt')
        return { fileId: '112', clean: true, pinned: false, bytes: 0 }
      },
      stop: async () => {},
    }),
  })
  const action = (op) =>
    service.action({ op, id: a.id, grant: a.grant, receipt: receipt.id, path: 'override.txt' })
  await action('enable')
  db.put('activity', { ...receipt, subject: 'wrong' })
  await assert.rejects(action('migrate'), /connection/)
  db.put('activity', receipt)
  await assert.rejects(action('migrate'), /mismatch/)
  fail = false
  race = true
  await assert.rejects(action('migrate'), /changed/)
  assert.equal(db.list('nativeFiles').length, 0)
  race = false
  const result = await action('migrate')
  assert.deepEqual(actions, ['add', 'state'])
  assert.equal(result.receipt, receipt.id)
  assert.equal(result.path, receipt.remote)
  await action('rollback')
  assert.equal(db.list('nativeFiles')[0].hash, receipt.hash)
  assert.equal(db.get('activity', receipt.id).type, 'Verified upload')
})
