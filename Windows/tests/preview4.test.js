const test = require('node:test'),
  assert = require('node:assert/strict')
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  c = require('node:crypto')
const state = require('../app/state')
function fixture(t) {
  const dir = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-4-'))
  const db = state(dir)
  t.after(() => {
    db.close()
    fs.rmSync(dir, { recursive: true, force: true })
  })
  return { dir, db }
}
test('W2 · restart distinguishes unstarted files, uncertain dispatch and separate receipts', (t) => {
  const { dir, db } = fixture(t)
  const jobs = require('../app/batches')
  const account = db.put('accounts', { id: 'a', name: 'One', grant: 'approved' })
  const files = Array.from({ length: 5 }, (_, i) => ({
    path: 'disk/' + i,
    key: 'ref' + i,
    identity: 'stamp' + i,
    output: i + '.txt',
  }))
  const review = { token: 'initial', source: { id: 'disk' }, account, files, move: true }
  const b = jobs.start(db, review)
  for (let i = 0; i < 4; i++) jobs.mark(db, b, i, 'started')
  const receipt = { batch: b.id, entry: files[0].key }
  db.put('activity', { ...receipt, id: 'one', type: 'Recycle', recoverable: true })
  db.put('activity', { ...receipt, entry: files[1].key, id: 'two', type: 'Verified upload' })
  db.put('uploads', { ...receipt, entry: files[2].key, id: 'three' })
  const reopened = state(dir)
  try {
    const rows = jobs.status(reopened, reopened.list('activity'), reopened.list('uploads'))
    assert.deepEqual(
      rows[0].files.map((x) => x.state),
      [
        'Moved · bin verified',
        'Copy verified · check original',
        'Check transfer queue',
        'Interrupted · inspect both locations',
        'Not started',
      ]
    )
    const r = jobs.remaining(reopened, b.id)
    assert.deepEqual(r.outputs, ['4.txt'])
    assert(!r.move)
    reopened.put('accounts', { ...account, grant: 'other' })
    assert.throws(() => jobs.remaining(reopened, b.id), /changed/)
    reopened.put('accounts', account)
    const next = { ...review, token: 'next', previous: b.id, move: false, files: r.items }
    assert.throws(() => jobs.start(reopened, { ...next, files }), /already/)
    jobs.start(reopened, next)
    assert.throws(() => jobs.start(reopened, next), /already/)
    assert.throws(() => jobs.remaining(reopened, b.id), /No unstarted/)
  } finally {
    reopened.close()
  }
})
test('W3 · eligibility outranks preference, exact receipts, recent success, estimate and space', () => {
  const { rank } = require('../app/space-plan')
  const accounts = ['work', 'preferred', 'match', 'fast', 'slow', 'unknown'].map((id, i) => ({
    id,
    owner: i ? 'Personal' : 'Work',
    preferred: i <= 1,
    grant: id,
  }))
  const now = 10 * 864e5,
    size = 2e9
  const report = {
    space: Object.fromEntries(accounts.map((a, i) => [a.id, { free: (10 + i) * 1e9, checked: now }])),
  }
  const item = { size, path: 'one', identity: 'stamp' }
  const history = accounts.slice(2).map((a, i) => ({
    account: a.id,
    grant: a.grant,
    size,
    type: 'Verified upload',
    hash: 'ok',
    version: 'v',
    source: 'one',
    identity: i ? 'other' : 'stamp',
    time: i === 3 ? 1 : now,
    elapsed: i * 100 + 1,
  }))
  const get = () => rank(accounts, size, report, now, size, [item], history)
  assert.deepEqual(
    get().map((r) => r.account.id),
    accounts
      .slice(1)
      .map((a) => a.id)
      .concat('work')
  )
  assert.match(get()[1].reason, /preferred/i)
  assert.equal(get()[1].matches.length, 1)
  accounts[2].grant = 'new'
  assert.equal(get().find((r) => r.account.id === 'match').matches.length, 0)
  report.space.preferred.free = size
  assert.equal(get()[0].account.id, 'fast')
  assert.equal(get()[0].estimate, 101)
})
test('W2 · rechecking reads all bytes and rejects a changed grant or revision', async (t) => {
  const { db } = fixture(t)
  db.put('accounts', { id: 'a', grant: 'g' })
  const data = Buffer.from('abc')
  let value = 'abc',
    rev = 'v',
    calls = 0
  db.put('activity', {
    id: 'r',
    account: 'a',
    type: 'Verified upload',
    remote: 'p',
    grant: 'g',
    version: JSON.stringify(['v', null, 3, null]),
    size: 3,
    hash: c.hash('sha256', data),
  })
  const verify = require('../app/transfers')({
    db,
    remote: () => 'a:p',
    run: async (args, o, s, bytes) => {
      calls++
      if (args[0] === 'cat') bytes(Buffer.from(value))
      else return JSON.stringify({ Size: 3, ID: rev })
    },
  }).recheck
  value = 'ab'
  await assert.rejects(verify({ id: 'r' }), /readback/)
  assert(!db.get('activity', 'r').rechecked)
  value = 'abc'
  await verify({ id: 'r' })
  assert(db.get('activity', 'r').rechecked)
  rev = 'second'
  await assert.rejects(verify({ id: 'r' }), /version/)
  db.put('accounts', { id: 'a', grant: 'next' })
  const count = calls
  await assert.rejects(verify({ id: 'r' }), /original account/)
  assert.equal(calls, count)
})
test('W4/W5 · cloud names only, shared listing, bounded pages, revocation, expiry and failure purge', async (t) => {
  const { db } = fixture(t)
  const account = db.put('accounts', { id: 'a', grant: 'g' })
  let calls = 0,
    now = 1000,
    fail = false
  let rows = Array.from({ length: 10000 }, (_, i) => ({
    Name: 'Résultat' + i,
    ID: 'secret',
    Size: 99,
    Hashes: { test: 'private' },
  }))
  const catalog = require('../app/catalog')(
    db,
    async () => {
      calls++
      if (fail) throw Error('access lost')
      return rows
    },
    () => now
  )
  assert.equal(catalog.search({}).folders.length, 0)
  const r = { ...account, dir: 'Photos' }
  await Promise.all([catalog.index(r), catalog.list(r)])
  assert.equal(calls, 1)
  assert(!JSON.stringify(db.list('catalog')).match(/private|secret|Size/))
  const page = catalog.search({ query: 'RE\u0301SULTAT', offset: 60 })
  assert.equal(page.results.length, 60)
  assert.equal(page.results[0].name, 'Résultat60')
  assert.equal(page.count, 10000)
  rows.push({ Name: 'more' })
  await assert.rejects(catalog.index(r), /smaller/)
  assert.equal(catalog.search({ query: 'rés' }).count, 10000)
  assert.equal(catalog.search({}, { a: true }).folders.length, 0)
  rows = [{ Name: 'new' }]
  await catalog.index(r)
  now += 7 * 864e5
  assert.equal(catalog.search({}).folders.length, 0)
  await catalog.index(r)
  db.put('accounts', { ...account, grant: 'different' })
  assert.equal(catalog.search({}).folders.length, 0)
  db.put('accounts', account)
  await catalog.index(r)
  fail = true
  await assert.rejects(catalog.list(r), /access lost/)
  assert.equal(db.list('catalog').length, 0)
})
test('W4 · drive trial drains pending work, tests each namespace once, rolls back and never starts two writers', async (t) => {
  const { db } = fixture(t)
  const a = db.put('accounts', { id: 'one', name: 'First', grant: 'g1' })
  db.put('accounts', { id: 'two', name: 'Second', grant: 'g2' })
  db.put('accounts', { id: 'three', name: 'Blocked', recoveryOnly: true })
  db.put('activity', { id: 'move', type: 'Recycle', shortcut: 'old.lnk', remote: 'p', version: '1' })
  const settings = () => db.get('settings', 'user') || {}
  let mounted = null,
    sequence = 0,
    pending = 1,
    ok = true,
    occupied = false
  const drive = {
    connect: async (to) => {
      assert(!mounted)
      mounted = to + ':'
      sequence++
    },
    eject: async () => {
      if (pending) throw Error('pending')
      mounted = null
    },
    status: () => ({ pending }),
    mounted: () => !!mounted,
    active: () => false,
    mountId: () => sequence,
    mountedLetter: () => mounted,
  }
  const attempts = []
  const routes = require('../app/routes')({
    drive,
    db,
    settings,
    occupied: () => occupied,
    probe: async (path) => {
      assert(mounted)
      attempts.push(path)
      return { isDirectory: () => ok }
    },
  })
  const plan = () => routes.plan({ to: 'G' })
  assert.throws(plan, /outstanding/)
  pending = 0
  const first = plan()
  assert.equal(first.links[0].version, '1')
  occupied = true
  await assert.rejects(
    routes.apply(first, () => false),
    /unused/
  )
  occupied = false
  const stale = plan()
  db.put('accounts', { ...a, grant: 'new' })
  await assert.rejects(
    routes.apply(stale, () => false),
    /changed/
  )
  assert.equal(sequence, 0)
  ok = false
  await assert.rejects(
    routes.apply(plan(), () => false),
    /folder/
  )
  assert(!mounted && !settings().letter)
  ok = true
  attempts.length = 0
  const j = plan()
  await routes.apply(j, () => false)
  assert.deepEqual(attempts, ['G:\\First', 'G:\\Second'])
  assert(!mounted)
  assert.equal(settings().letter, 'G')
  assert.equal(routes.latest().rollback, 'F')
  await assert.rejects(
    routes.apply(j, () => false),
    /again/
  )
  await routes.apply(routes.plan({ to: 'F' }), () => false)
  assert.equal(settings().letter, 'F')
  assert.equal(db.get('activity', 'move').shortcut, 'old.lnk')
})
test('W6 · local text and invoice fonts preserve supported text and fail closed on missing glyphs', async (t) => {
  const { dir } = fixture(t)
  const { documentJob } = require('../app/studio')
  const { info } = require('../app/files')
  const path = p.join(dir, 'input.txt')
  const text = 'Résumé — κόσμος Привет €\nनमस्ते भारत\n' + 'W'.repeat(3500)
  fs.writeFileSync(path, text)
  const pdf = await documentJob([info(path)], { mode: 'Create PDF' }, () => {})
  assert(pdf.pages > 1)
  const output = p.join(dir, 'sample.pdf')
  fs.writeFileSync(output, pdf.bytes)
  const read = await documentJob([info(output)], { mode: 'PDF text' }, () => {})
  const plain = read.bytes.toString()
  for (const expected of ['Résumé', 'κόσμος', 'Привет', '€'])
    assert(plain.includes(expected), plain.slice(0, 90))
  assert.equal(plain.match(/W/g).length, 3500)
  assert.equal(fs.readFileSync(path, 'utf8'), text)
  const args = {
    mode: 'Invoice',
    amount: 75,
    tax: 5,
    seller: 'Мария',
    buyer: 'Ελένη',
    description: 'Café',
    date: '2026-12-31',
    number: '10',
    gstin: '123',
  }
  const invoice = await documentJob([], args, () => {})
  assert.equal(invoice.pages, 1)
  await assert.rejects(
    documentJob([], { ...args, buyer: '無' }, () => {}),
    /font unavailable/
  )
  await assert.rejects(
    documentJob([], { ...args, description: 'W'.repeat(80) }, () => {}),
    /Shorten/
  )
})
test('W8 · restrict unsubscribe handoff to a reviewed web address or one bare email address', () => {
  const { destination } = require('../app/inbox')
  assert.equal(destination('mailto:leave@example.invalid'), 'mailto:leave@example.invalid')
  assert.equal(destination('https://example.invalid/out'), 'https://example.invalid/out')
  for (const value of [
    'file:///test',
    'javascript:void(0)',
    'https://user@company.example/',
    'https://127.0.0.1/',
    'https://machine.internal/',
    'mailto:name@example.invalid?bcc=x@y.test',
    'mailto:user@ex.invalid%0d%0anext',
  ])
    assert.throws(() => destination(value))
})
test('W9 · opt-in counts use exact receipts, exclude prior activity and export only totals', (t) => {
  const { dir, db } = fixture(t)
  const { outcomes } = require('../app/pilot')
  const day = 86400000
  const put = (j) => db.put('activity', j)
  const move = {
    type: 'Recycle',
    id: 'moveid',
    upload: 'uploadid',
    remote: 'private/path',
    account: 'accountid',
    hash: 'secret',
    time: 102,
    version: 'v',
  }
  put({ ...move, time: 1, id: 'old' })
  assert.equal(outcomes(db), null)
  assert.equal(outcomes(db, { action: 'start' }, 100).completedMoves, 0)
  put({ ...move, reopened: 109 })
  put({ type: 'Copy', time: 100, id: 'copy' })
  const restore = {
    type: 'Verified download',
    source: move.remote,
    receipt: move.id,
    id: 'r',
    account: move.account,
    hash: move.hash,
    time: 110,
    version: 'v',
  }
  put({ ...restore, version: 'mismatch' })
  assert.equal(outcomes(db, {}, 120).restoredMoves, 0)
  put(restore)
  put({ ...restore, id: 'second' })
  put({ type: 'Studio', id: 'wk4', time: 22 * day })
  const r = outcomes(db, {}, 29 * day)
  assert.equal(r.verifiedReopen, 1)
  assert.equal(r.completedMoves, 1)
  assert.equal(r.restoredMoves, 1)
  assert.equal(r.weekFourRepeat, 1)
  assert.equal(r.purchases, null)
  const folder = p.join(dir, 'out')
  fs.mkdirSync(folder)
  const report = fs.readFileSync(
    outcomes(db, { action: 'export', folder }, 29 * day, p.join(dir, 'app')),
    'utf8'
  )
  assert(!/secret|path|accountid|private|uploadid|moveid/.test(report))
  assert.deepEqual(JSON.parse(report), r)
  outcomes(db, { action: 'stop' })
  assert.equal(outcomes(db), null)
  assert(db.get('activity', move.id))
})
test('W2 · a partial download cannot resume on a replacement parent even if its stage was moved', async (t) => {
  const { db, dir } = fixture(t)
  const folder = p.join(dir, 'destination'),
    other = p.join(dir, 'old')
  fs.mkdirSync(folder)
  let calls = 0
  const manager = require('../app/transfers')({
    db,
    remote: () => '',
    notify: () => {},
    run: async (args) => {
      calls++
      if (args[0] === 'lsjson') return JSON.stringify({ Size: 5, ID: 'abc' })
      throw Error('offline')
    },
  })
  await assert.rejects(manager.download({ id: 'a', folder, path: 'name.dat' }), /offline/)
  const [j] = db.list('transfers')
  const total = calls
  fs.renameSync(folder, other)
  fs.mkdirSync(folder)
  fs.renameSync(p.join(other, p.basename(j.tmp)), j.tmp)
  await assert.rejects(manager.resume(j), /Destination folder changed/)
  assert.equal(calls, total)
  assert(fs.existsSync(j.tmp))
})
test('W1/W3 · hold active documents and files with a replacement parent', (t) => {
  const { db, dir } = fixture(t)
  const { placement } = require('../app/scope'),
    { info } = require('../app/files')
  const base = p.join(dir, 'files'),
    old = p.join(dir, 'original')
  fs.mkdirSync(base)
  const path = p.join(base, 'Office.docx')
  fs.writeFileSync(path, 'example')
  const file = info(path)
  const marker = p.join(base, '~$fice.docx')
  const review = (x) => placement(x, db, p.join(dir, 'private'))
  fs.writeFileSync(marker, 'open')
  assert.throws(() => review(file), /Close the document/)
  fs.unlinkSync(marker)
  const row = review(file)
  fs.renameSync(base, old)
  fs.mkdirSync(base)
  fs.renameSync(p.join(old, file.name), path)
  assert.throws(() => review(row), /Source folder changed/)
})
test('W4 · mounted reopen requires the same grant, complete digest and uninterrupted mount', async (t) => {
  const { db } = fixture(t)
  db.put('accounts', { id: 'a', name: 'Personal', grant: 'grant' })
  const job = db.put('activity', {
    id: 'move',
    type: 'Recycle',
    hash: 'abc',
    account: 'a',
    grant: 'grant',
    size: 4,
    remote: 'test/f.txt',
  })
  let instance = 0,
    mode = 'changed'
  const drive = { mountedLetter: () => 'F:', mountId: () => instance, status: () => ({}) }
  const route = require('../app/routes')({
    db,
    drive,
    settings: () => ({}),
    run: async (action, args) => {
      assert.equal(action, 'trashCheck')
      assert.equal(args.path, 'F:\\Personal\\test\\f.txt')
      if (mode === 'disconnect') instance++
      return { hash: mode === 'changed' ? 'different' : job.hash, size: 4 }
    },
  })
  await assert.rejects(
    route.reopen(job, () => false),
    /differs/
  )
  mode = 'disconnect'
  await assert.rejects(
    route.reopen(job, () => false),
    /Mount/
  )
  assert(!db.get('activity', job.id).reopened)
  mode = 'same'
  await route.reopen(job, () => false)
  assert(db.get('activity', job.id).reopened)
  db.put('accounts', { id: 'a', name: 'Personal', grant: 'new' })
  await assert.rejects(
    route.reopen(job, () => false),
    /Mount/
  )
})
test('W7 · only dedicated caches from a recognized product and publisher can be offered', () => {
  const { applicationRoots } = require('../app/care')
  const roots = [
    { owner: 'chrome', review: true },
    { owner: 'chrome', review: false },
    { owner: 'another', review: true },
  ]
  const app = { name: 'Google Chrome', publisher: 'Google LLC' }
  assert.deepEqual(applicationRoots(app, roots), [roots[0]])
  assert.deepEqual(applicationRoots({ ...app, publisher: 'Unknown' }, roots), [])
  assert.deepEqual(applicationRoots({ ...app, name: 'Google Chrome backup' }, roots), [])
})
