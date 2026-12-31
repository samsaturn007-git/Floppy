const test = require('node:test'),
  assert = require('node:assert/strict')
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  crypto = require('node:crypto')
function profile(t) {
  const base = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-final-')),
    root = p.join(base, 'profile')
  const db = require('../app/state')(root)
  t.after(() => {
    db.close()
    fs.rmSync(base, { recursive: true, force: true })
  })
  return { base, root, db }
}
test('W4 · clean drive switch preserves the mounted state and restores the previous letter after a failed probe', async (t) => {
  const { db } = profile(t)
  db.put('accounts', { id: 'a', name: 'Files', grant: 'one' })
  let mount = 'F:',
    instance = 1,
    pending = 0,
    probeOK = false
  const drive = {
    active: () => false,
    mounted: () => !!mount,
    mountedLetter: () => mount,
    mountId: () => instance,
    status: () => ({ pending }),
    connect: async (to) => {
      assert(!mount)
      mount = to + ':'
      instance++
    },
    eject: async () => {
      assert(!pending)
      mount = null
    },
  }
  const settings = () => db.get('settings', 'user') || {}
  const routes = require('../app/routes')({
    drive,
    db,
    settings,
    occupied: () => false,
    probe: async () => ({ isDirectory: () => probeOK }),
  })
  const plan = () => routes.plan({ to: 'G' })
  const stale = plan()
  instance++
  await assert.rejects(routes.apply(stale, () => false))
  assert.equal(mount, 'F:')
  const busy = plan()
  pending = 1
  await assert.rejects(routes.apply(busy, () => false))
  assert.equal(mount, 'F:')
  pending = 0
  await assert.rejects(
    routes.apply(plan(), () => false),
    /account folder/
  )
  assert.equal(mount, 'F:')
  assert(!settings().letter)
  probeOK = true
  await routes.apply(plan(), () => false)
  assert.equal(mount, 'G:')
  assert.equal(settings().letter, 'G')
  assert.equal(routes.latest().rollback, 'F')
})
test('W4 · scoped cache, TTL, LRU release, partial downloads and dirty data stay isolated', () => {
  const { rangeCache, usage, eviction } = require('../app/native-cache')
  let now = 1000
  const cache = rangeCache(6, () => now),
    r = { key: 'k', account: 'a', grant: 'g', subject: 's' },
    x = { id: 'x', version: '1', size: 4, bytes: 4, clean: true, fileId: '1', lastRead: 123 }
  cache.put(r, x, 3, Buffer.from('abc'))
  assert.equal(cache.get(r, x, 4, 2).toString(), 'bc')
  assert(!cache.get({ ...r, grant: 'g2' }, x, 4, 2))
  assert(!cache.get(r, { ...x, version: '2' }, 4, 2))
  cache.put(r, x, 10, Buffer.from('xyz'))
  cache.get(r, x, 3, 2)
  cache.put(r, x, 17, Buffer.from('q'))
  assert(!cache.get(r, x, 10, 1))
  now += 16000
  assert(!cache.get(r, x, 3, 1))
  const items = [
    { ...x, pinned: true },
    { ...x, clean: false },
    { ...x, bytes: 1 },
    { ...x, lastRead: 900 },
    x,
  ]
  assert.deepEqual(usage(items, [{ size: 5 }]), { clean: 9, pinned: 4, dirty: 4, staged: 5 })
  assert.equal(eviction(items, 8, 100000), x)
  assert(!eviction(items, 9, 100000))
  assert(!eviction(items, 1, 2000))
})
test('W4 · pin requires independent full readback and a stable matching local file', async (t) => {
  const { db, root } = profile(t),
    a = { id: 'a', grant: 'g', subject: 'd'.repeat(64) }
  db.put('accounts', a)
  let pinned = false,
    local = 'abc',
    bad = false,
    fetch,
    reads = 0
  const manager = require('../app/cloud-root')({
    root,
    db,
    notify() {},
    remote() {},
    start(bin, r, create, reader) {
      fetch = reader
      return {
        ready: Promise.resolve('1'),
        stop: async () => {},
        command: async (op, x, digest) => {
          if (op === 'pin') pinned = true
          if (op === 'unpin') pinned = false
          if (op === 'verify' && digest !== crypto.hash('sha256', local)) throw Error('Readback differs')
          return { fileId: '7', bytes: pinned ? 3 : 0, clean: true, pinned }
        },
      }
    },
    run: async (args, o, input, binary) => {
      const q = JSON.parse(input)
      if (binary) {
        reads++
        return Buffer.from('abc').subarray(q.Offset, q.Offset + q.Length)
      }
      return JSON.stringify({
        version: (q.Digest && bad ? 'f' : 'a').repeat(64),
        size: 3,
        ...(q.Digest ? { digest: crypto.hash('sha256', 'abc') } : {}),
      })
    },
  })
  const act = (op, params) => manager.action({ op, id: a.id, grant: a.grant, ...params })
  await act('enable')
  const x = await act('add', { path: 'A.txt' })
  const ref = { file: x.id }
  await Promise.all([fetch(x.id, 0, 3), fetch(x.id, 1, 1)])
  assert.equal(reads, 1)
  bad = true
  await assert.rejects(act('pin', ref), /verification failed/)
  bad = false
  local = 'bad'
  await assert.rejects(act('pin', ref), /Readback differs/)
  assert(!manager.status().files[0].pinVerified)
  local = 'abc'
  assert((await act('pin', ref)).pinVerified)
  assert.equal(manager.status().usage.pinned, 3)
  assert(!(await act('unpin', ref)).pinVerified)
  await act('rollback')
})
test('W6 · invoice drafts recompute cents, ignore supplied totals and render all twelve lines', async (t) => {
  const { root, base } = profile(t),
    invoice = require('../app/invoice')
  const { processJob } = require('../app/studio'),
    { info } = require('../app/files')
  const line = { description: 'Setup', quantity: 3, price: '0.10', tax: 5 }
  const sample = { split: 'CGST + SGST', lines: [line, { ...line, price: '0.50', quantity: 1, tax: 18 }] }
  const model = invoice(sample)
  assert.equal(model.subtotal, 80)
  assert.equal(model.total, 91)
  assert.deepEqual(model.breakdown, [
    ['CGST', 5],
    ['SGST', 6],
  ])
  assert.throws(() => invoice({ lines: [{ ...line, price: '1.005' }] }))
  assert.throws(() => invoice({ lines: [{ ...line, price: '999999999.99', quantity: 9999 }] }))
  assert.throws(() => invoice({ lines: Array(13).fill(line) }))
  const job = (mode, data, items = []) =>
    processJob({ root, folder: base, items, options: { ...data, mode } })
  const options = {
    seller: 'Floppy',
    buyer: 'Customer',
    number: '005',
    date: '2027-01-01',
    split: sample.split,
    lines: Array.from({ length: 12 }, (_, i) => ({ ...line, description: 'Item ' + (i + 1) })),
  }
  const output = await job('Invoice draft', options)
  const data = JSON.parse(fs.readFileSync(output.target))
  data.total = 1
  data.lines[0].amount = 9999
  fs.writeFileSync(output.target, JSON.stringify(data))
  const draft = await job('Read invoice draft', {}, [info(output.target)])
  assert.deepEqual(draft, invoice(options).draft)
  const pdf = await job('Invoice', draft)
  const result = await job('PDF text', {}, [info(pdf.target)])
  const text = fs.readFileSync(result.target, 'utf8')
  assert.match(text, /Item\s*12/)
  assert.match(text, /INR\s*3\.84/)
  data.format = 'unknown'
  fs.writeFileSync(output.target, JSON.stringify(data))
  await assert.rejects(job('Read invoice draft', {}, [info(output.target)]), /Unsupported invoice/)
})
test('W6 · image export validates every source and range before publishing all selected pages in order', async (t) => {
  const { base, root } = profile(t)
  const {
      pdf: { PDFDocument },
      PNG,
    } = require('../app/assets/studio.cjs'),
    { info } = require('../app/files')
  const doc = await PDFDocument.create(),
    files = []
  for (let i = 1; i <= 3; i++) {
    doc.addPage([100 * i, 250])
    const name = p.join(base, i + '.pdf')
    fs.writeFileSync(name, await doc.save())
    files.unshift(info(name))
  }
  const run = (items, pages) =>
    require('../app/studio').processJob({ root, folder: base, items, options: { mode: 'Page PNG', pages } })
  await assert.rejects(run(files, '1-2'), /valid ranges/)
  assert(!fs.readdirSync(base).some((x) => x.endsWith('.png')))
  const rows = await run(files.slice(0, 2), '2,1-2')
  assert.deepEqual(
    rows.map((r) => PNG.sync.read(fs.readFileSync(r.target)).width),
    [400, 200, 400, 400, 200, 400]
  )
  assert(rows.every((x) => crypto.hash('sha256', fs.readFileSync(x.target)) === x.hash))
  assert.equal((await run(files.slice(0, 1))).length, 3)
})
test('W4 · placeholder pages stay bounded and isolated after rollback, another connection and identity replacement', (t) => {
  const { db, root } = profile(t)
  const file = (i) => ({
    id: String(i),
    route: 'active',
    name: i + '.txt',
    path: i + '.txt',
    bytes: 10,
    size: 10,
    clean: true,
    version: '1',
  })
  db.atomic(() => {
    for (let i = 0; i < 10000; i++) db.put('nativeFiles', file(i))
    db.put('nativeFiles', { ...file(10001), route: 'other' })
    db.put('nativeFiles', { ...file(10002), pendingAlias: '9' })
  })
  const index = () => db.native('active')
  const head = index().page()
  assert.equal(head.count, 10000)
  assert.equal(head.files.length, 75)
  assert.equal(index().page(9975).files.length, 25)
  assert.deepEqual(index().page(0, ['2.txt', '10001.txt']).mapped, ['2.txt'])
  assert.equal(index().totals.clean, 100000)
  db.put('nativeFiles', { ...file(8), clean: false, seen: 10, fileId: '7' })
  assert.equal(index().totals.dirty, 10)
  assert(index().dirty.has('8'))
  assert.throws(() =>
    db.atomic(() => {
      db.drop('nativeFiles', '9')
      throw Error('abort')
    })
  )
  assert.equal(index().page().count, 10000)
  const other = require('../app/state')(root)
  other.drop('nativeFiles', '8')
  other.close()
  assert.equal(index().page().count, 9999)
  assert.equal(index().totals.dirty, 0)
  db.atomic(() => {
    db.put('nativeFiles', { ...file(9), id: 'next', origin: '9.txt', originVersion: '1', path: 'moved.txt' })
    db.drop('nativeFiles', '9')
  })
  assert.equal(index().names.get('9.TXT'), 'next')
  assert.equal(index().paths.size, 9999)
  assert.equal(db.native('other').page().count, 1)
})
test('W3 · identical pending pages share a drive pause but do not reuse results across edits or accounts', async (t) => {
  const { db } = profile(t)
  for (const id of ['a', 'b']) db.put('accounts', { id, grant: 'grant-' + id })
  let loads = 0,
    letter = 'F:',
    mounts = 0
  const access = require('../app/access')({
    db,
    drive: {
      independent: true,
      mountedLetter: () => letter,
      mounted: () => !!letter,
      eject: async () => {
        letter = null
      },
      status: () => ({}),
      connect: async () => {
        mounts++
        letter = 'F:'
      },
    },
  })
  const page = (id = 'a', dir = 'files') => access.withDrive(async () => ++loads, { id, page: { dir } })
  const first = page()
  assert.equal(first, page())
  await Promise.all([first, page('b'), page('a', 'other')])
  assert.equal(loads, 3)
  assert.equal(mounts, 1)
  const second = page()
  const edit = access.withDrive(async () => {}, { id: 'a' })
  const third = page()
  assert.notEqual(second, third)
  await Promise.all([second, edit, third])
  assert.equal(loads, 5)
  const stale = page()
  db.put('accounts', { id: 'a', grant: 'different' })
  await assert.rejects(stale, /changed/)
  await page()
  assert.equal(loads, 6)
})
test('W7 · global package scopes and environment managers respect exclusions and directory boundaries', (t) => {
  const { base, db } = profile(t),
    care = require('../app/care')
  const scope = p.join(base, 'Yarn', 'Data', 'global', 'node_modules', '@tools')
  for (const dir of [
    p.join(scope, 'one'),
    p.join(scope, 'two'),
    p.join(base, 'Volta', 'tools', 'image', 'node', 'v20'),
    p.join(base, '.pyenv', 'pyenv-win', 'versions', '3.11'),
  ])
    fs.mkdirSync(dir, { recursive: true })
  if (process.platform !== 'win32') fs.symlinkSync(p.join(scope, 'one'), p.join(scope, 'alias'), 'dir')
  db.put('settings', { id: 'user', exclude: [p.join(scope, 'two')] })
  const rows = care.packages(db, base, base, base)
  assert.deepEqual(rows.map((x) => x.name).sort(), ['3.11', '@tools/one', 'v20'])
})
test('W8 · newly delivered mail never shifts earlier pages, renumbering blocks stale links and selections', async (t) => {
  const client = new (require('node:events').EventEmitter)()
  let exists = 205,
    seq = 6,
    changes = false
  Object.assign(client, {
    capabilities: new Set(),
    list: async () => [],
    connect: async () => {},
    close() {},
    mailboxOpen: async () => ({ uidValidity: 4, exists }),
    fetchAll: async (range, fields, opts) => {
      assert(!fields.source && !fields.bodyParts)
      if (opts?.uid) {
        assert.deepEqual(range, [6])
        return [{ uid: 6, seq: changes ? seq-- : seq }]
      }
      const [first, last] = range.split(':').map(Number)
      assert(last - first < 200)
      return Array.from({ length: last - first + 1 }, (_, i) => ({
        uid: i + first,
        size: 120,
        internalDate: new Date(),
        headers: Buffer.from('List-Unsubscribe: <https://example.invalid/review>'),
      }))
    },
  })
  const box = require('../app/inbox')(() => client)
  t.after(() => box.clear())
  const s = await box.request({
    action: 'connect',
    host: 'example.invalid',
    password: 'test',
    user: 'fixture',
  })
  const link = await box.request({ action: 'destination', token: s.token, uid: 6 })
  exists += 500
  changes = true
  await assert.rejects(box.request({ action: 'older', token: s.token }), /order changed/)
  changes = false
  seq = 6
  const page = await box.request({ action: 'older', token: s.token })
  assert.equal(page.rows.length, 205)
  assert.equal(page.rows.at(-1).uid, 1)
  await assert.rejects(box.request({ action: 'handoff', token: page.token, id: link.id }), /again/)
})
