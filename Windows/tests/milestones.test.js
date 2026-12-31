const test = require('node:test'),
  assert = require('node:assert/strict')
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  crypto = require('node:crypto')
const plan = require('../app/space-plan'),
  library = require('../app/library'),
  state = require('../app/state')
const { info, stamp, digest, scan } = require('../app/files')
function fixture(t) {
  const folder = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-milestones-'))
  const root = p.join(folder, 'state')
  const db = state(root)
  t.after(() => {
    db.close()
    fs.rmSync(folder, { recursive: true, force: true })
  })
  return { folder, root, db }
}
test('W1 · changes, independent volume history and precise exclusions', (t) => {
  const { folder, root } = fixture(t)
  const a = p.join(folder, 'a'),
    b = p.join(folder, 'b')
  fs.writeFileSync(a, 'sample')
  fs.writeFileSync(b, 'other')
  assert.deepEqual(
    scan(folder, { exclude: [root, a] }).items.map((x) => x.path),
    [b]
  )
  const before = library.compare(null, [info(a), info(b)])
  fs.writeFileSync(b, 'different')
  const changes = library.compare(before.current, [info(b)]).changes
  assert.deepEqual(changes, { added: [], changed: [b], missing: [a] })
  assert.equal(require('../app/scope').inside(a, a + '-backup'), false)
  assert.deepEqual(
    plan
      .priority(
        [
          { id: 'D', free: 1e9, total: 100e9 },
          { id: 'C', free: 9e9, total: 256e9 },
        ],
        'C'
      )
      .map((v) => v.id),
    ['C', 'D']
  )
})
test('W2 · interrupted upload recovers by readback of one immutable name, never another create', async (t) => {
  const { db, root, folder } = fixture(t),
    file = p.join(folder, 'export.dat')
  fs.writeFileSync(file, 'intact')
  db.put('accounts', { id: 'a', provider: 'Local folder' })
  let creates = 0,
    stored,
    remoteName
  const run = async (args, opts, stdin, stream) => {
    if (args[0] === 'copyto') {
      stored = fs.readFileSync(file)
      remoteName = args[2]
      creates++
      throw Error('Lost reply')
    }
    assert.equal(args[1], remoteName)
    if (args[0] === 'lsjson') return JSON.stringify({ ID: 'v1', Size: stored.length })
    stream(stored)
  }
  const open = () =>
    require('../app/uploads')({ db, root, run, remote: (id, path) => id + ':' + path, notify: () => {} })
  await assert.rejects(open().upload({ id: 'a', path: file }), /Lost reply/)
  const [job] = db.list('uploads')
  assert.equal(job.phase, 'Action needed')
  stored = Buffer.from('mutate')
  await assert.rejects(open().resumeUpload(job), /verification failed/)
  assert.equal(fs.readFileSync(file, 'utf8'), 'intact')
  stored = Buffer.from('intact')
  await open().resumeUpload(job)
  assert.equal(creates, 1)
  assert.equal(db.list('uploads').length, 0)
  assert.equal(db.list('activity')[0].hash, digest(file))
})
test('W2 · quota holds survive restart, block resume before deadline and store no session credentials', async (t) => {
  const { db, root, folder } = fixture(t),
    file = p.join(folder, 'export.zip')
  fs.writeFileSync(file, 'payload')
  db.put('accounts', { id: 'a', provider: 'Google Drive' })
  let uploads = 0
  const until = Date.now() + 600000
  const run = async (args, opts, stdin, raw, env) => {
    if (args[0] === 'floppy-identity') return '4'.repeat(64)
    uploads++
    assert.equal(env.FLOPPY_UPLOAD_DIGEST, digest(file))
    fs.writeFileSync(p.join(env.FLOPPY_TRANSFER_REPLY, 'reply.json'), JSON.stringify({ status: 429, until }))
    throw Error('Temporary error')
  }
  const open = () =>
    require('../app/uploads')({ db, root, run, remote: (id, path) => id + ':' + path, notify: () => {} })
  await assert.rejects(open().upload({ id: 'a', path: file }))
  const [job] = db.list('uploads')
  assert.equal(job.phase, 'Waiting')
  assert.equal(job.until, until)
  await assert.rejects(open().resumeUpload(job), /pause/)
  assert.equal(uploads, 1)
})
test('W2 · restore receipt rejects changed bytes even under the same remote metadata', async (t) => {
  const { db, folder } = fixture(t)
  db.put('activity', { id: 'r', account: 'a', remote: 'file.txt', hash: crypto.hash('sha256', 'old') })
  const run = async (args, opts, stdin, stream) => {
    if (args[0] === 'lsjson') return JSON.stringify({ Size: 3, ID: 'same' })
    if (typeof stream === 'function') stream(Buffer.from('new'))
    else return Buffer.from('new')
  }
  const manager = require('../app/transfers')({ db, run, remote: () => '', notify: () => {} })
  await assert.rejects(manager.download({ id: 'a', path: 'file.txt', folder, receipt: 'r' }), /Readback/)
  assert.equal(fs.existsSync(p.join(folder, 'file.txt')), false)
})
test('W3 · 9 GB → 14 GB → at most 32 GB, 36 GB of traffic, no D: credit', () => {
  const volume = { id: 'C', free: 9e9, total: 256e9, target: 30e9 }
  const item = {
    identity: 'export',
    volume: 'C',
    path: 'C:\\Exports\\Film.mov',
    size: 18e9,
    allocated: 18e9,
    modified: 1,
    access: 1,
    kind: 'Video',
  }
  const downloads = [
    { identity: 'cache', volume: 'C', allocated: 5e9 },
    { identity: 'edit', volume: 'C', allocated: 7e9, dirty: true },
  ]
  const result = plan.plan(
    volume,
    [
      item,
      item,
      { ...item, identity: 'two', volume: 'D' },
      { ...item, identity: 'unknown', allocationKnown: false },
    ],
    downloads
  )
  assert.deepEqual(
    [result.clean, result.intermediate, result.pending, result.maximum, result.traffic, result.gap],
    [5e9, 14e9, 18e9, 32e9, 36e9, 0]
  )
  assert.equal(plan.plan(volume, [{ ...item, modified: Date.now() }], downloads).gap, 16e9)
  const accounts = ['personal', 'small', 'employer', 'unknown'].map((id, i) => ({
    id,
    provider: 'OneDrive',
    owner: ['Personal', 'Personal', 'Work', 'Unassigned'][i],
  }))
  const now = Date.now(),
    space = Object.fromEntries(
      accounts.map((a) => [a.id, { free: a.id === 'small' ? 12e9 : 50e9, checked: now }])
    )
  const choices = () =>
    plan
      .rank(accounts, item.size, { space, reserved: { personal: 4e9 } }, now)
      .filter((x) => x.fits)
      .map((x) => x.account.id)
  assert.deepEqual(choices(), ['personal'])
  for (const checked of [undefined, now + 1, now - 61000]) {
    space.personal.checked = checked
    assert.deepEqual(choices(), [])
  }
  space.personal = { free: 23e9, checked: now }
  assert.deepEqual(choices(), [])
})
test('W4 · complete dirty copies available without credentials, changed coverage invalidates export', (t) => {
  const { root } = fixture(t),
    cache = p.join(root, 'Cache')
  for (const dir of ['vfsMeta', 'vfs']) fs.mkdirSync(p.join(cache, dir, 'floppy'), { recursive: true })
  const path = p.join(cache, 'vfs', 'floppy', 'save')
  const meta = p.join(cache, 'vfsMeta', 'floppy', 'save')
  fs.writeFileSync(path, 'offline')
  const read = () => require('../app/cloud').cached(cache)
  fs.writeFileSync(meta, JSON.stringify({ Dirty: true, Size: 7, Rs: [{ Pos: 0, Size: 7 }] }))
  assert.equal(read().items[0].identity, stamp(path))
  fs.writeFileSync(meta, JSON.stringify({ Dirty: true, Size: 7, Rs: [{ Pos: 0, Size: 5 }] }))
  assert.deepEqual(read().items, [])
  assert.equal(read().pending, 1)
})
test('W5 · local date chips, unknown sources, literal fallback, no complete URL retention', () => {
  const now = new Date(2026, 11, 31, 13)
  const q = library.parse('last week’s PDFs from WhatsApp coast', now)
  const hindi = library.parse('pichle hafte ke PDF', now)
  assert.equal(q.after, hindi.after)
  assert.equal(q.before, hindi.before)
  assert.equal(new Date(q.after).getDay(), 1)
  assert.equal(new Date(q.before).getHours(), 0)
  const origin = library.origin('[ZoneTransfer]\r\nHostUrl=https://web.whatsapp.com/secret?token=demo\r\n')
  assert.equal(origin, 'whatsapp')
  assert.equal(library.origin('HostUrl=file:///private'), 'unknown')
  const x = { name: 'Invoice', ext: 'pdf', modified: q.after, origin, text: 'coast' }
  assert.ok(library.match(x, q))
  assert.ok(!library.match({ ...x, modified: q.before }, q))
  assert.ok(!library.match({ ...x, text: 'other' }, q))
})
test('W6 · offline PDFs, QR decode, OCR, invoice, collision and source guard', async (t) => {
  const { root, folder } = fixture(t)
  const { processJob } = require('../app/studio')
  const copy = (name) => {
    const path = p.join(folder, name)
    fs.copyFileSync(p.join('tests', name), path)
    return info(path)
  }
  const pdf = copy('sample.pdf'),
    png = copy('sample.png')
  const job = (items, mode, options = {}) =>
    processJob({ root, folder, items, options: { mode, ...options } })
  const a = await job([pdf, pdf], 'Merge PDF', { rotate: 90, numberPages: true })
  assert.equal(a.pages, 2)
  assert.equal((await job([pdf, pdf], 'Two-up print')).pages, 1)
  assert.equal((await job([pdf, pdf], 'A4 pages')).pages, 2)
  assert.equal((await job([pdf], 'Merge PDF', { signature: fs.readFileSync(png.path) })).pages, 1)
  const { PNG } = require('../app/assets/studio.cjs')
  const portrait = p.join(folder, 'photo.png')
  fs.writeFileSync(portrait, PNG.sync.write(new PNG({ width: 350, height: 450 })))
  assert.equal((await job([info(portrait)], 'Photo sheet')).pages, 1)
  await assert.rejects(job([png], 'Photo sheet'), /portrait/)
  assert.deepEqual(await job([info(a.target)], 'Count'), [2])
  assert.notEqual((await job([pdf, pdf], 'Merge PDF')).target, a.target)
  await assert.rejects(job([pdf], 'Merge PDF', { pages: '2' }), /page/)
  for (const mode of ['Compact PDF', 'Page PNG', 'PDF text', 'Searchable PDF']) {
    const j = await job([pdf], mode)
    assert.equal(digest(j.target), j.hash)
  }
  const compact = await job([pdf], 'Compact PDF', { limit: 500000 })
  assert.ok(compact.size > 0 && compact.size <= 500000)
  const before = fs.readdirSync(folder)
  await assert.rejects(job([pdf], 'Compact PDF', { limit: 100 }), /Cannot fit/)
  assert.deepEqual(fs.readdirSync(folder), before)
  const searchable = await job([png], 'Searchable PDF')
  const words = await job([info(searchable.target)], 'PDF text')
  assert.match(fs.readFileSync(words.target, 'utf8'), /invoice/i)
  const qr = await job([], 'QR', { text: 'https://example.invalid/test' })
  assert.equal((await job([info(qr.target)], 'Read QR')).text, 'https://example.invalid/test')
  assert.equal(
    (await job([], 'Invoice', { description: 'Design', amount: 100, tax: 18, number: 1 })).pages,
    1
  )
  assert.equal(pdf.identity, stamp(pdf.path))
  fs.appendFileSync(pdf.path, 'changed')
  await assert.rejects(job([pdf], 'Merge PDF'), /changed/)
})
test(
  'W6 · local video output reopens and seeks, oversized results never publish',
  { skip: !require('../app/media').ready() },
  async (t) => {
    const { root, folder } = fixture(t)
    const file = p.join(folder, 'video.webm')
    fs.copyFileSync('tests/video.webm', file)
    const job = (limit) =>
      require('../app/studio').processJob({
        root,
        folder,
        items: [info(file)],
        options: { mode: 'Media', ext: 'mp4', start: 0.1, end: 1.7, speed: 1, limit },
      })
    const [clip] = await job(0)
    assert.equal(clip.hash, digest(clip.target))
    await assert.rejects(job(128))
    assert.equal(fs.readdirSync(folder).filter((x) => x.endsWith('.mp4')).length, 1)
  }
)
test('W7 · unknown, shared, running, excluded and power restrictions default to keep', () => {
  const care = require('../app/care'),
    cache = { owner: 'chrome', review: true }
  const app = { name: 'Google Chrome', publisher: 'Google LLC' }
  const other = { name: 'Example', publisher: 'Example Inc' }
  assert.equal(care.residual(app, [other], []).owner, 'chrome')
  for (const [apps, processes] of [
    [[], []],
    [[app], []],
    [[other], ['Chrome']],
    [[{ ...other, publisher: 'Google LLC' }], []],
  ]) {
    assert.equal(care.residual(app, apps, processes).owner, undefined)
  }
  assert.equal(care.decision(cache, []), 'Review cache')
  for (const state of [null, ['Chrome']]) assert.notEqual(care.decision(cache, state), 'Review cache')
  assert.notEqual(care.decision({}, []), 'Review cache')
  assert.notEqual(care.decision(cache, [], false), 'Review cache')
  const rule = { enabled: true, next: 100 }
  assert.equal(care.due(rule, 101, { idle: 600 }), true)
  for (const k of ['busy', 'locked', 'battery'])
    assert.equal(care.due(rule, 101, { idle: 600, [k]: true }), false)
})
test('W8 · clipboard opt-in, sensitive formats, explicit queue, expiry and lock clearing', () => {
  const history = require('../app/privacy').history()
  history.record('disabled')
  history.set(true)
  history.record('token', ['ExcludeClipboardContentFromMonitorProcessing'])
  history.record('Password = something')
  assert.equal(history.list().items.length, 0)
  history.record('Save this')
  const id = history.list().items[0].id
  history.act('queue', id)
  assert.equal(history.list().queue.length, 1)
  let copied
  history.act('next', null, (v) => (copied = v))
  assert.equal(copied, 'Save this')
  assert.equal(history.list(Date.now() + 900001).items.length, 0)
  history.record('clear')
  history.reset()
  assert.equal(history.list().items.length, 0)
})
test('W9 · preview limits, transfer, expiry and transactional rollback preserve recovery', (t) => {
  const { db } = fixture(t),
    { preview } = require('../app/pilot')
  db.put('activity', { id: 'a', hash: 'preserve' })
  const run = (args, time = 10) => preview(db, args, time)
  run({ choice: 0 })
  assert.throws(() => run({ platform: 'Mac' }))
  run({ platform: 'Windows' })
  run({ platform: 'Windows' })
  assert.throws(() => run({ platform: 'Windows' }))
  assert.equal(run({ platform: 'Windows', replace: 1 }).devices.length, 2)
  assert.throws(() => run({ platform: 'Windows', replace: 1 }, 20 * 864e5))
  run({ reset: true })
  assert.throws(() =>
    db.atomic(() => {
      db.drop('activity', 'a')
      throw Error('exit')
    })
  )
  assert.equal(db.get('activity', 'a').hash, 'preserve')
})
test('W2 · resume through a torn range and publish a verified checkpoint offline', async (t) => {
  const { folder, db } = fixture(t)
  const body = Buffer.from('one version of the file')
  let fault = true,
    accessible = true
  const run = async (args, _opts, _input, readback) => {
    assert(accessible, 'No account access expected')
    if (args[0] === 'lsjson') return JSON.stringify({ ID: 'current', Size: body.length })
    if (fault) throw Error('Disconnected')
    if (typeof readback === 'function') return readback(body)
    return body
  }
  const manager = require('../app/transfers')({
    db,
    run,
    remote: () => {
      assert(accessible)
      return 'a:file'
    },
    notify: () => {},
  })
  await assert.rejects(manager.download({ id: 'a', path: 'movie.mp4', folder }), /Disconnected/)
  const [job] = db.list('transfers')
  fault = false
  fs.appendFileSync(job.tmp, 'wrong')
  await assert.rejects(manager.resume(job), /Uncommitted/)
  assert.equal(fs.readFileSync(job.tmp, 'utf8'), 'wrong')
  fs.writeFileSync(job.tmp, body.subarray(0, 7))
  const put = db.put
  db.put = (kind, item) => {
    put(kind, item)
    if (kind === 'transfers' && item.verified) throw Error('Exit before publish')
  }
  await assert.rejects(manager.resume(job), /Exit before publish/)
  db.put = put
  assert(!fs.existsSync(job.target))
  accessible = false
  const target = await manager.resume(job)
  assert.deepEqual(fs.readFileSync(target), body)
  assert.equal(db.list('activity').length, 1)
  assert.equal(db.list('transfers').length, 0)
})

test(
  'W3 · reviewed name, quota loss, policy revocation and single-use placement',
  { skip: process.platform === 'win32' },
  async (t) => {
    const { folder, root, db } = fixture(t)
    const disk = p.join(root, 'Disk')
    fs.mkdirSync(disk)
    const original = p.join(folder, 'render.mov')
    fs.writeFileSync(original, 'sample render')
    const id = 'personal'
    const account = {
      id,
      grant: 'original',
      provider: 'Google Drive',
      owner: 'Personal',
      name: 'Project archive',
    }
    db.put('accounts', account)
    let free = 12e9,
      sent = []
    const drive = {
      mountedLetter: () => null,
      capacity: async () => ({ space: { [id]: { free, checked: Date.now() } } }),
      upload: async (args) => {
        sent.push(args)
        return 'Floppy Archive/' + args.planned + '/' + args.output
      },
    }
    const manager = require('../app/storage')({
      root,
      db,
      drive,
      test: root,
      run: async () => ({ hash: digest(original) }),
      settings: () => ({}),
    })
    const [volume] = await manager.volumes()
    const review = (output) =>
      manager.reviewPlan({ volume: volume.id, id, items: [info(original)], outputs: [output] })
    await assert.rejects(review('../escape.mov'))
    await assert.rejects(review('change.exe'))
    const first = await review('Edited.mov')
    free = 0
    await assert.rejects(manager.place(first), /Space/)
    free = 12e9
    await assert.rejects(manager.place(first), /expired/)
    const second = await review('Edited.mov')
    db.put('accounts', { ...account, owner: 'Blocked' })
    await assert.rejects(manager.place(second), /personal/)
    db.put('accounts', account)
    const third = await review('Edited.mov')
    db.put('accounts', { ...account, grant: 'replacement' })
    await assert.rejects(manager.place(third))
    assert.equal(sent.length, 0)
    const valid = await review('Edited.mov')
    assert.ok(valid.files[0].to.endsWith('/Edited.mov'))
    await manager.place(valid)
    assert.equal(sent.length, 1)
    assert.equal(sent[0].output, 'Edited.mov')
    assert.equal(fs.readFileSync(original, 'utf8'), 'sample render')
  }
)
test('W2 · interrupted retirement never replays deletion or assumes a changed link is ours', (t) => {
  const { folder, db } = fixture(t)
  const { link, ownedLink, reconcile } = require('../app/retirement')
  const source = p.join(folder, 'original.txt'),
    shortcut = source + '.lnk'
  fs.writeFileSync(source, 'keep')
  const job = {
    id: 'move',
    source,
    shortcut,
    identity: stamp(source),
    cloudTarget: 'F:\\data.txt',
    type: 'Recycle',
  }
  const shell = {
    writeShortcutLink(file, op, { target }) {
      fs.writeFileSync(file, target, { flag: 'wx' })
      return true
    },
    readShortcutLink(file) {
      return { target: fs.readFileSync(file, 'utf8') }
    },
  }
  db.put('intents', job)
  job.shortcutIdentity = link(shell, job)
  assert.ok(ownedLink(shell, job))
  assert.throws(() => link(shell, job))
  fs.appendFileSync(shortcut, 'other')
  assert.equal(ownedLink(shell, job), false)
  assert.match(reconcile(db, job, false).type, /retained/)
  assert.equal(db.list('intents').length, 0)
  assert.equal(fs.readFileSync(source, 'utf8'), 'keep')
  assert.equal(fs.readFileSync(shortcut, 'utf8'), job.cloudTarget + 'other')
})

test('W5 · portable plugin contains all local runtime dependencies and no personal state', async (t) => {
  const { folder } = fixture(t)
  const dir = p.join(folder, 'app')
  fs.mkdirSync(p.join(dir, 'locales'), { recursive: true })
  for (const name of [
    'Floppy.exe',
    'floppy-agent.exe',
    'LICENSE',
    'LICENSES.chromium.html',
    'chrome_100_percent.pak',
    'chrome_200_percent.pak',
    'd3dcompiler_47.dll',
    'dxcompiler.dll',
    'electron_wer.dll',
    'ffmpeg.dll',
    'icudtl.dat',
    'resources.pak',
    'snapshot_blob.bin',
    'v8_context_snapshot.bin',
    'vk_swiftshader.dll',
    'vk_swiftshader_icd.json',
    'vulkan-1.dll',
    'locales/en-US.pak',
  ])
    fs.writeFileSync(p.join(dir, name), 'fixture')
  const plugin = require('../app/plugin')
  await plugin(folder, dir, true, async (op, { path }) => {
    assert.equal(op, 'zip')
    const entry = p.join(path, 'resources/app/app/agent.js')
    assert.ok(fs.statSync(p.join(p.dirname(entry), 'assets/koffi/build/koffi/win32_x64/koffi.node')).size > 0)
    const output = require('child_process').execFileSync(process.execPath, [entry, '--desktop-plugin'], {
      env: { ...process.env, LOCALAPPDATA: folder },
      input: '{"id":1,"method":"initialize"}\n{"id":2,"method":"tools/list"}\n',
      encoding: 'utf8',
    })
    const [handshake, tools] = output
      .trim()
      .split('\n')
      .map((x) => JSON.parse(x))
    assert.equal(handshake.result.serverInfo.version, require('../package.json').version)
    assert.equal(tools.result.tools.length, 6)
    assert(
      !fs
        .readdirSync(path, { recursive: true })
        .some(
          (x) =>
            /\.(db|conf|floppykit|bin)$/.test(x) && !x.endsWith('_blob.bin') && !x.endsWith('snapshot.bin')
        )
    )
  })
})
