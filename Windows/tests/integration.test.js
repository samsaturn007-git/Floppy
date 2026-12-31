const test = require('node:test'),
  assert = require('node:assert/strict')
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  c = require('node:crypto')
const { promisify } = require('node:util')
const exec = promisify(require('node:child_process').execFile)
const bin = p.resolve(process.platform === 'win32' ? 'build/floppy-drive.exe' : 'build/test-drive')
function fixture(t) {
  const base = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-rc-')),
    root = p.join(base, 'data')
  const db = require('../app/state')(root)
  t.after(() => {
    db.close()
    fs.rmSync(base, { recursive: true, force: true })
  })
  return { base, db, root }
}
test('W3 · account lanes share one clean mount pause, block reentry and fence configuration changes', async (t) => {
  const { db } = fixture(t)
  const events = []
  let letter = 'F:',
    resume
  const drive = {
    independent: true,
    mountedLetter: () => letter,
    mounted: () => !!letter,
    status: () => ({ pending: 0 }),
    eject: async () => {
      events.push('pause')
      letter = null
    },
    connect: async () => {
      letter = 'F:'
      events.push('connected')
    },
  }
  const access = require('../app/access')({ db, drive, notify() {} })
  for (const id of ['first', 'other']) db.put('accounts', { id, grant: id })
  const slow = access.withDrive(
    async () => {
      events.push('running')
      await new Promise((r) => {
        resume = r
      })
      events.push('finished')
    },
    { id: 'first' }
  )
  const next = access.withDrive(() => events.push('queued'), { id: 'first' })
  const fast = access.withDrive(() => events.push('other'), { id: 'other' })
  assert(access.busy('first'))
  assert(!access.busy('unrelated'))
  const config = access.withDrive(() => events.push('config'))
  assert(access.busy('unrelated'))
  await fast
  assert.deepEqual(events, ['pause', 'running', 'other'])
  resume()
  await Promise.all([slow, next, config])
  assert(events.indexOf('queued') > events.indexOf('finished'))
  assert(events.indexOf('config') > events.indexOf('queued'))
  assert.equal(letter, 'F:')
  assert(!access.busy())
  assert(!access.busy('unrelated'))
})
test(
  'W3 · parallel encrypted section updates preserve both accounts and block cross-account reads',
  { skip: !fs.existsSync(bin) },
  async (t) => {
    const { base, root, db } = fixture(t)
    const safeStorage = {
      isEncryptionAvailable: () => true,
      encryptString: (s) => Buffer.from(s),
      decryptString: (b) => b.toString(),
    }
    const cloud = require('../app/cloud').drive({ root, db, bin, safeStorage })
    for (const name of ['Left', 'Right']) {
      const path = p.join(base, name)
      fs.mkdirSync(path)
      fs.writeFileSync(p.join(path, name + '.txt'), name)
      await cloud.add({ name, provider: 'Local folder', path })
    }
    const accounts = db.list('accounts')
    const config = p.join(root, 'connections.conf')
    const command = (id, ...args) =>
      exec(bin, ['--config', config, '--ask-password=false', ...args], {
        env: {
          ...process.env,
          FLOPPY_SCOPE: id,
          FLOPPY_KEY: fs.readFileSync(p.join(root, 'key.bin'), 'utf8'),
        },
      })
    const [a, b] = accounts
    const isolated = JSON.parse((await command(a.id, 'config', 'dump')).stdout)
    assert.deepEqual(Object.keys(isolated), [a.id])
    await assert.rejects(command(a.id, 'lsjson', b.id + ':'))
    await Promise.all(
      accounts.map(async (a) => {
        const names = await cloud.page({ id: a.id })
        assert.equal(names.rows[0].Name, a.name + '.txt')
        const next = p.join(base, a.name + '2')
        fs.mkdirSync(next)
        fs.writeFileSync(p.join(next, 'second.txt'), a.name)
        await command(a.id, 'config', 'update', a.id, 'remote', next, '--non-interactive', '--no-output')
      })
    )
    const all = JSON.parse((await command('', 'config', 'dump')).stdout)
    for (const a of accounts) assert.equal(all[a.id].remote, p.join(base, a.name + '2'))
    assert(!fs.readFileSync(config).includes(Buffer.from('second.txt')))
    const results = await Promise.all(
      accounts.map((a) => cloud.upload({ id: a.id, path: p.join(base, a.name, a.name + '.txt') }))
    )
    for (const [i, a] of accounts.entries())
      assert.equal(fs.readFileSync(p.join(base, a.name + '2', results[i]), 'utf8'), a.name)
  }
)
function native(t) {
  const { base, root, db } = fixture(t)
  const a = { id: 'account', grant: 'grant', subject: 'b'.repeat(64), provider: 'WebDAV' }
  db.put('accounts', a)
  const remote = new Map([
    ['Books/A/résumé.txt', 'A1'],
    ['Books/B/résumé.txt', 'B1'],
  ])
  const files = new Map()
  let changed,
    fetches = 0,
    calls = 0,
    crash = false,
    editDuring = false
  const run = async (args, o, input, binary) => {
    const q = JSON.parse(input)
    assert.equal(q.Subject, a.subject)
    if (args[0] === 'floppy-tree') {
      if (q.Dir === 'Books')
        return JSON.stringify([
          { IsDir: true, Name: 'A' },
          { IsDir: true, Name: 'B' },
          { Name: 'Unsafe.exe', Size: 2 },
          { Name: '../bad', IsDir: true },
        ])
      return JSON.stringify([{ Name: 'résumé.txt', Size: 2 }])
    }
    assert.equal(args[0], 'floppy-range')
    const body = remote.get(q.Path)
    assert(body)
    if (binary) {
      fetches++
      return Buffer.from(body).subarray(q.Offset, q.Offset + q.Length)
    }
    return JSON.stringify({ version: c.hash('sha256', body), size: Buffer.byteLength(body) })
  }
  const start = (bin, r, create, read, closed, onChanged) => {
    changed = onChanged
    return {
      ready: Promise.resolve('55'),
      stop: async () => {},
      command: async (op, x, token, next) => {
        if (op === 'add' && !files.has(x.name))
          files.set(x.name, { id: x.id, clean: true, fileId: String(files.size + 1) })
        const f = files.get(x.name)
        if (f?.id !== x.id) throw Error('Stale placeholder')
        if (op === 'snapshot')
          fs.writeFileSync(p.join(root, 'Edit-' + token + '.part'), f.body, { flag: 'wx' })
        if (op === 'commit') {
          if (editDuring) f.body = 'A3'
          if (c.hash('sha256', f.body) !== token) throw Error('Changed while saving')
          f.id = next
          f.clean = true
          if (crash) throw Error('Lost commit response')
        }
        return { fileId: f.fileId, clean: f.clean, pinned: false, bytes: 0 }
      },
    }
  }
  const upload = async (args, hash) => {
    const mount = db.get('nativeRoute', 'current')
    assert(mount.enabled)
    const identity = require('../app/files').stamp(args.path)
    const job = {
      nativeEdit: args.nativeEdit,
      id: args.jobId,
      account: a.id,
      grant: a.grant,
      identity,
      source: args.path,
      session: true,
      hash,
    }
    assert(require('../app/native-edits').permitted(db, root, job))
    assert(!require('../app/native-edits').permitted(db, root, { ...job, source: p.join(base, 'other') }))
    calls++
    const name = 'Floppy Archive/' + args.jobId + '/' + args.output
    const body = fs.readFileSync(args.path, 'utf8')
    remote.set(name, body)
    db.put('activity', {
      ...job,
      subject: a.subject,
      size: body.length,
      remote: name,
      type: 'Verified upload',
    })
  }
  const recheck = async ({ id }) => {
    const receipt = db.get('activity', id)
    assert.equal(receipt.hash, c.hash('sha256', remote.get(receipt.remote)))
    if (raceRemote) remote.set(receipt.remote, 'A4')
  }
  let raceRemote = false
  const manager = () =>
    require('../app/cloud-root')({ root, db, start, run, upload, recheck, remote() {}, notify() {} })
  let m = manager()
  const action = (op, params) => m.action({ op, id: a.id, grant: a.grant, ...params })
  return {
    db,
    remote,
    files,
    counts: () => ({ calls, fetches }),
    action,
    status: () => m.status(),
    tick: () => m.track(),
    async restart() {
      await m.close()
      m = manager()
      await action('refresh')
    },
    dirty(x) {
      const f = files.get(x.name)
      f.body = 'A2'
      f.clean = false
      changed(x.id, false)
    },
    remoteRace() {
      raceRemote = true
    },
    failCommit() {
      crash = true
    },
    race() {
      editDuring = true
    },
  }
}
test('W4 · folder sync handles duplicate leaf names, skips unsafe paths and retains both remote versions', async (t) => {
  const n = native(t)
  await n.action('enable')
  await assert.rejects(n.action('link', { path: 'Books/../outside' }))
  await n.action('link', { path: 'Books' })
  const treeID = n.status().trees[0].id
  await n.action('pauseTree', { treeID })
  await n.restart()
  await n.tick()
  assert.equal(n.files.size, 0)
  await n.action('scan', { treeID })
  await n.tick()
  assert.equal(n.status().trees[0].phase, 'Complete')
  assert.equal(n.status().trees[0].skipped, 2)
  assert.equal(n.files.size, 2)
  n.remote.set('Books/A/résumé.txt', 'A2')
  await n.action('scan', { treeID })
  await n.tick()
  assert.equal(n.files.size, 3)
  assert.equal(n.counts().fetches, 0)
  await n.action('unlink', { treeID })
  assert.equal(n.status().trees.length, 0)
  assert.equal(n.db.list('treeQueue').length, 0)
  assert.equal(n.files.size, 3)
})
for (const scenario of ['success', 'lost commit', 'competing edit'])
  test('W4 · versioned edit ' + scenario + ' preserves the original and never repeats upload', async (t) => {
    const n = native(t)
    await n.action('enable')
    const file = await n.action('add', { path: 'Books/A/résumé.txt' })
    n.dirty(file)
    await n.tick()
    assert.equal(n.counts().calls, 0)
    if (scenario === 'lost commit') n.failCommit()
    if (scenario === 'competing edit') n.race()
    await n.action('writeback', { writeback: true })
    if (scenario === 'success') await n.tick()
    else {
      await assert.rejects(n.tick(), /Lost commit|Changed while/)
      await n.restart()
      if (scenario === 'lost commit') await n.action('saveVersion', { file: file.id })
      else {
        assert.equal(n.files.get(file.name).body, 'A3')
        assert.equal(n.status().edits.length, 1)
        await assert.rejects(n.action('rollback'), /keep the stage/)
        assert(n.status().enabled)
        await n.action('writeback', { writeback: false })
        await n.action('keepStage', { file: file.id })
        assert(!n.status().files[0].clean)
      }
    }
    assert.equal(n.status().edits.length, 0)
    assert.equal(n.counts().calls, 1)
    assert.equal(n.remote.get(file.path), 'A1')
    assert([...n.remote.values()].includes('A2'))
    if (scenario !== 'competing edit') {
      assert(n.status().files[0].clean)
      assert.equal(n.remote.get(n.status().files[0].path), 'A2')
    }
    await n.action('rollback')
  })
test('W4 · competing change at the verified destination stops a rebind', async (t) => {
  const n = native(t)
  await n.action('enable')
  const file = await n.action('add', { path: 'Books/A/résumé.txt' })
  n.dirty(file)
  await n.tick()
  n.remoteRace()
  await assert.rejects(n.action('saveVersion', { file: file.id }), /Cloud version changed/)
  assert.equal(n.files.get(file.name).id, file.id)
  assert.equal(n.status().edits.length, 1)
  assert.equal(n.counts().calls, 1)
})
test('W6 · guided matte follows color boundaries, removes a central island and preserves partial opacity', () => {
  const { guidedCutout } = require('../app/retouch')
  const f = { width: 41, height: 41, data: new Uint8ClampedArray(41 * 41 * 4) }
  for (let y = 0; y < 41; y++)
    for (let x = 0; x < 41; x++) {
      const r = Math.hypot(x - 20, y - 20)
      f.data.set(r < 16 && r > 4 ? [250, 70, 20, 190] : [20 + x, 30, 240, 255], 4 * (41 * y + x))
    }
  assert.throws(() => guidedCutout(f, []))
  guidedCutout(f, [
    { x: 10, y: 20, keep: true },
    { x: 20, y: 20, keep: false },
  ])
  const alpha = (x) => f.data[4 * (41 * 20 + x) + 3]
  assert.deepEqual([1, 7, 20, 33, 40].map(alpha), [0, 190, 0, 190, 0])
})
test('W6 · layout preflight rejects external, active, duplicate, traversal and executable Office parts', () => {
  const { officePackage } = require('../app/office-layout')
  const { editable } = require('../app/documents')
  const { zipSync, unzipSync } = require('../app/assets/documents.cjs')
  const good = editable(['hello']).bytes
  assert(officePackage(good, 'docx').length)
  const z = unzipSync(good)
  for (const [name, content] of [
    ['word/vbaProject.bin', 'x'],
    ['word/Document.xml', '<a/>'],
    ['word/../bad.xml', '<a/>'],
    ['word/other.xml', '<!DOCTYPE a><a/>'],
    ['word/a.xml', '<f>WEBSERVICE()</f>'],
    ['word/_rels/document.xml.rels', '<Relationship Target="https://host/x" TargetMode="External"/>'],
    ['word/_rels/document.xml.rels', '<Relationship Target="&#x5c;&#x5c;host"/>'],
  ])
    assert.throws(() => officePackage(zipSync({ ...z, [name]: Buffer.from(content) }), 'docx'))
})
test('W7 · startup reports group case variants and distinguish unknown delays', () => {
  const { startupSummary } = require('../app/care')
  const rows = startupSummary([
    { name: 'a', duration: 40, time: 1 },
    { name: 'A', duration: 80, time: 2, delay: 19 },
    { name: 'b', duration: 20, time: 1 },
    { name: 'c', duration: -1, time: 1 },
  ])
  assert.deepEqual(rows, [
    { name: 'A', count: 2, median: 60, worst: 80, latest: 2, delay: 19 },
    { name: 'b', count: 1, median: 20, worst: 20, latest: 1, delay: null },
  ])
})
test('W7 · project breakdown accounts for nested modules, hides managed locations and reports environments', (t) => {
  const { base, db } = fixture(t),
    care = require('../app/care')
  for (const rel of [
    'node_modules/@scope/lib/out',
    'node_modules/private',
    'node_modules/excluded',
    '.conda/envs/a',
  ]) {
    const dir = p.join(base, rel)
    fs.mkdirSync(dir, { recursive: true })
    fs.writeFileSync(p.join(dir, 'data'), Buffer.alloc(8192))
  }
  db.put('locations', { id: 'managed', type: 'Sync', path: p.join(base, 'node_modules/private') })
  db.put('settings', { id: 'user', exclude: [p.join(base, 'node_modules/excluded')] })
  const [row] = care.projectStorage(base, db, () => {})
  assert.equal(row.skipped, 2)
  assert.deepEqual(row.largest, [['@scope/lib', row.size]])
  assert.equal(care.packages(db, base, base, base)[0].manager, 'Conda environment')
})
test('W8 · queued and starred items survive capacity pressure, reorder and expire', () => {
  const h = require('../app/privacy').history()
  h.set(true)
  const now = Date.now()
  h.record('one')
  h.record('two')
  const [a, b] = h.list().items
  for (const x of [a, b]) h.act('queue', x.id)
  h.act('earlier', b.id)
  for (let i = 0; i < 60; i++) h.record('item ' + i)
  assert.deepEqual(h.list().queue, [b.id, a.id])
  let pasted
  h.act('next', null, (x) => (pasted = x))
  assert.equal(pasted, 'one')
  assert.deepEqual(h.list(now + 910000).queue, [])
})
test('W8 · refresh updates IMAP flags and expires previous plans without reading bodies', async () => {
  const client = new (require('node:events').EventEmitter)()
  let seen = false
  Object.assign(client, {
    capabilities: new Set(['MOVE', 'UIDPLUS']),
    list: async () => [{ specialUse: '\\Archive', path: 'Saved' }],
    connect: async () => {},
    close() {},
    mailboxOpen: async () => ({ uidValidity: 5, exists: 1 }),
    fetchAll: async (range, fields) => {
      assert(fields.flags && !fields.bodyParts && !fields.source)
      return [
        { uid: 1, flags: new Set(seen ? ['\\Seen', '\\Flagged'] : []), internalDate: new Date(), size: 80 },
      ]
    },
  })
  const box = require('../app/inbox')(() => client)
  const s = await box.request({ action: 'connect', user: 'a', host: 'mail.invalid', password: 'x' })
  assert.equal(s.rows[0].read, false)
  const plan = await box.request({ action: 'review', ids: [1], folder: 'Archive', token: s.token })
  seen = true
  const r = await box.request({ action: 'refresh', token: s.token })
  assert(r.rows[0].read && r.rows[0].flagged)
  await assert.rejects(box.request({ action: 'move', token: r.token, id: plan.id }))
  box.clear()
})
test('W9 · publisher seat limit, rotation, lost response, signed release, expiry and revoke across restarts', async (t) => {
  const { base, db } = fixture(t),
    { privateKey: key, publicKey } = c.generateKeyPairSync('ed25519')
  const { licensing, handler } = require('../licensing/service')
  let now = Date.now(),
    lost = false
  const options = { path: p.join(base, 'publisher.db'), key, now: () => now, leaseMs: 60000 }
  let service = licensing(options)
  const server = require('node:http').createServer(handler({ request: (req) => service.request(req) }))
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve))
  t.after(async () => {
    await new Promise((resolve) => server.close(resolve))
    service.close()
  })
  const endpoint = 'http://127.0.0.1:' + server.address().port + '/lease'
  const { id, code } = service.issue(1)
  const { device, product } = { device: c.randomUUID(), product: 'Floppy.Windows' }
  const other = () => service.request({ action: 'activate', code, nonce: c.randomUUID(), product, device })
  const broker = require('../app/activation')({
    db,
    config: { publicKey, endpoint: 'https://publisher.invalid/lease' },
    now: () => now,
    safeStorage: {
      isEncryptionAvailable: () => true,
      encryptString: (x) => Buffer.from(x),
      decryptString: (x) => x.toString(),
    },
    http: async (url, options) => {
      const reply = await fetch(endpoint, options)
      if (lost) {
        lost = false
        assert(reply.ok)
        await reply.arrayBuffer()
        throw Error('No response')
      }
      return reply
    },
  })
  assert.equal((await fetch(endpoint)).status, 400)
  assert.equal(
    (
      await fetch(endpoint, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: 'x'.repeat(4097),
      })
    ).status,
    413
  )
  assert((await broker({ action: 'activate', code })).active)
  assert.throws(other)
  const before = db.get('entitlements', 'windows')
  lost = true
  await assert.rejects(broker({ action: 'renew' }), /No response/)
  service.close()
  service = licensing(options)
  assert((await broker({ action: 'renew' })).active)
  assert.notEqual(before.refresh, db.get('entitlements', 'windows').refresh)
  assert.throws(() =>
    service.request({
      product,
      device: before.device,
      action: 'renew',
      nonce: c.randomUUID(),
      refresh: Buffer.from(before.refresh, 'base64').toString(),
    })
  )
  lost = true
  await assert.rejects(broker({ action: 'release' }), /No response/)
  assert(!(await broker({ action: 'release' })).active)
  assert(other().signature)
  await assert.rejects(broker({ action: 'activate', code }))
  now += 61000
  assert((await broker({ action: 'activate', code })).active)
  service.revoke(id)
  await assert.rejects(broker({ action: 'renew' }))
  assert(!(await broker({ action: 'release' })).active)
  assert.throws(other)
})
test('W1 · keeper reassignment requires current lock and exact content, and stays locked on failure', (t) => {
  const { base, root, db } = fixture(t)
  const { lockKeeper } = require('../app/search-index'),
    { stamp } = require('../app/files')
  const a = p.join(base, 'original'),
    b = p.join(base, 'copy'),
    hash = c.hash('sha256', 'ok')
  fs.writeFileSync(a, 'ok')
  fs.writeFileSync(b, 'no')
  const protect = (path, replace) =>
    lockKeeper(db, root, { hash, path, identity: stamp(path), replace }, () => {})
  protect(a)
  const first = db.get('keepers', hash)
  fs.unlinkSync(a)
  assert.throws(() => protect(b, first), /different/)
  fs.writeFileSync(b, 'ok')
  assert.throws(() => protect(b, { ...first, volume: 'changed' }))
  assert.equal(db.get('keepers', hash).path, a)
  protect(b, first)
  assert.equal(db.get('keepers', hash).previous, a)
  assert.equal(db.get('keepers', hash).path, b)
  assert.throws(() => protect(b, first), /previous/)
})
test('W2 · automatic recovery schedules one ready transfer per account and ignores revoked grants', (t) => {
  const { db } = fixture(t),
    { recoveryBatch } = require('../app/storage')
  for (const id of ['a', 'b', 'c', 'd']) db.put('accounts', { id, grant: 'valid' })
  for (const [id, account, updated, extra] of [
    ['a-new', 'a', 12, {}],
    ['a-old', 'a', 7, {}],
    ['a-paused', 'a', 1, { phase: 'Paused' }],
    ['b-old', 'b', 4, { grant: 'revoked' }],
    ['b', 'b', 8, { until: Date.now() + 60000 }],
    ['c', 'c', 5, { schema: 1, phase: 'Preparing', identity: 'original', parent: 'folder' }],
    ['d', 'd', 9, {}],
  ]) {
    db.put('uploads', { id, account, grant: 'valid', updated, phase: 'Waiting', ...extra })
  }
  assert.deepEqual(
    recoveryBatch(db, 4).map((x) => x.id),
    ['c', 'a-old', 'd']
  )
  assert.deepEqual(
    recoveryBatch(db, 1).map((x) => x.id),
    ['c']
  )
})
test('W8 · browser companion compares exact web addresses only with title permission and clears on revoke', async () => {
  const listeners = {},
    elements = {}
  const make = () => ({
    children: [],
    value: 'all',
    append(...kids) {
      this.children.push(...kids)
    },
    replaceChildren() {
      this.children = []
    },
    setAttribute() {},
  })
  for (const name of [
    'risk',
    'view',
    'access',
    'count',
    'summary',
    'tabs',
    'status',
    'check',
    'cookies',
    'logins',
    'history',
  ])
    elements[name] = make()
  let granted = false
  const event = (name) => ({
    addListener(fn) {
      listeners[name] = fn
    },
  })
  const tabs = ['https://host/a', 'https://host/a', 'https://host/b', 'https://host/a'].map((url, i) => ({
    url,
    title: 'Title ' + i,
    id: i,
    index: i,
    incognito: i === 3,
  }))
  const chrome = {
    permissions: {
      contains: async () => granted,
      request: async () => (granted = true),
      remove: async () => {
        granted = false
      },
      onRemoved: event('revoke'),
    },
    tabs: {
      query: async () => tabs,
      onCreated: event('created'),
      onRemoved: event('removed'),
      onActivated: event('active'),
      onUpdated: event('updated'),
    },
  }
  const document = { getElementById: (id) => elements[id], createElement: make }
  const script = fs.readFileSync(p.resolve('../Companion/Floppy-Tabs/popup.js'), 'utf8')
  await require('node:vm').runInNewContext(script, { chrome, document })
  assert.equal(elements.tabs.children.length, 3)
  assert.equal(elements.tabs.children[0].children[0].textContent, 'Tab 1')
  elements.view.value = 'duplicates'
  await elements.view.onchange()
  assert.equal(elements.tabs.children.length, 0)
  await elements.access.onclick()
  assert.equal(elements.tabs.children.length, 2)
  assert.match(elements.tabs.children[0].children[0].textContent, /2 matches/)
  await elements.access.onclick()
  assert.equal(elements.tabs.children.length, 0)
})
test('W6 · PDF export embeds local fonts for seven additional scripts', async (t) => {
  const { base } = fixture(t),
    path = p.join(base, 'languages.txt')
  fs.writeFileSync(path, 'ಕನ್ನಡ\nമലയാളം\nਪੰਜਾਬੀ\nଓଡ଼ିଆ\nසිංහල\nខ្មែរ\nລາວ')
  const reply = await require('../app/studio').documentJob(
    [{ path, ext: 'txt' }],
    { mode: 'Create PDF' },
    () => {}
  )
  const document = await require('../app/assets/studio.cjs').pdf.PDFDocument.load(reply.bytes)
  assert.equal(document.getPageCount(), 1)
  const names = document
    .getPage(0)
    .node.Resources()
    .get(require('../app/assets/studio.cjs').pdf.PDFName.of('Font'))
    .keys()
  assert(names.length >= 7)
})
