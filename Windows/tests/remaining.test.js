const test = require('node:test'),
  assert = require('node:assert/strict')
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os')
const { info, digest } = require('../app/files')
const state = require('../app/state')
function fixture(t) {
  const folder = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-next-'))
  const root = p.join(folder, 'state')
  const db = state(root)
  t.after(() => {
    db.close()
    fs.rmSync(folder, { recursive: true, force: true })
  })
  return { folder, root, db }
}
test('Studio · password copy readback and unsuccessful unlock preserve the encrypted input', async (t) => {
  const { folder, root, db } = fixture(t)
  const { processJob } = require('../app/studio')
  const path = p.join(folder, 'sample.pdf')
  fs.copyFileSync(p.join(__dirname, 'sample.pdf'), path)
  const original = digest(path)
  const job = (file, mode, password) =>
    processJob({ items: [info(file)], options: { mode, password }, root, folder })
  const locked = await job(path, 'Protect PDF', 'synthetic-test')
  assert.deepEqual(await job(locked.target, 'Count'), [null])
  await assert.rejects(job(locked.target, 'Unlock PDF', 'wrong-password'), /password/)
  assert.equal(db.list('activity').length, 1)
  const plain = await job(locked.target, 'Unlock PDF', 'synthetic-test')
  assert.deepEqual(await job(plain.target, 'Count'), [1])
  assert.equal(digest(path), original)
  assert.equal(digest(locked.target), locked.hash)
  assert(!JSON.stringify(db.list('activity')).includes('synthetic-test'))
})
test('Studio · inert Office, HTML and editable text round trip', async (t) => {
  const { importText, editable } = require('../app/documents')
  const { zipSync } = require('../app/assets/documents.cjs')
  const office = (obj) =>
    Buffer.from(
      zipSync(Object.fromEntries(Object.entries(obj).map(([key, text]) => [key, Buffer.from(text)])))
    )
  assert.equal(importText(editable(['A & B <text>']).bytes, 'docx'), 'A & B <text>')
  assert.equal(
    importText(
      Buffer.from('<script>NO</script><p>A &amp; B</p><img src="https://example.invalid/">'),
      'html'
    ),
    'A & B'
  )
  assert.throws(() => importText(office({ 'word/vbaProject.bin': 'no' }), 'docx'))
  assert.throws(() => importText(office({ 'word/document.xml': '<!DOCTYPE a><a/>' }), 'docx'))
  assert.equal(
    importText(
      office({
        'xl/sharedStrings.xml': '<sst><si><t>X</t></si></sst>',
        'xl/worksheets/sheet1.xml': '<row><c t="s"><v>0</v></c><c><v>42</v></c></row>',
      }),
      'xlsx'
    ),
    'X\t42'
  )
  assert.equal(importText(office({ 'ppt/slides/slide1.xml': '<p><t>Slides</t></p>' }), 'pptx'), 'Slides')
  const { folder } = fixture(t)
  const path = p.join(folder, 'letter.docx')
  fs.writeFileSync(path, editable(['Offline text']).bytes)
  const { documentJob } = require('../app/studio')
  const pdf = await documentJob([info(path)], { mode: 'Create PDF' }, () => {})
  const file = p.join(folder, 'result.pdf')
  fs.writeFileSync(file, pdf.bytes)
  const doc = await documentJob([info(file)], { mode: 'Editable DOCX' }, () => {})
  assert.equal(importText(doc.bytes, 'docx'), 'Offline text')
})
const media = require('../app/media')
test('Studio · probe, join, split and remux verify completed copies', { skip: !media.ready() }, async (t) => {
  const ctx = fixture(t)
  const files = ['one', 'two'].map((name) => {
    const path = p.join(ctx.folder, name + '.webm')
    fs.copyFileSync(p.join(__dirname, 'video.webm'), path)
    return info(path)
  })
  const run = (list, o) =>
    media({ ...ctx, files: list, o: { mode: 'Media', ext: 'webm', ...o }, validate() {}, progress() {} })
  const details = await run(files, { mode: 'Media details' })
  assert.equal(details.length, 2)
  const [joined] = await run(files, { action: 'Join' })
  assert.equal(joined.hash, digest(joined.target))
  const parts = await run([info(joined.target)], { action: 'Split', start: details[0].duration })
  assert.equal(parts.length, 2)
  const [copy] = await run(files.slice(0, 1), { action: 'Remux' })
  assert(copy.size > 0)
  await assert.rejects(run(files, { action: 'Join', speed: 2 }))
})
test('Storage · sustained target pressure, gaps and per-file limits', () => {
  const { sample } = require('../app/pressure')
  let disk = { target: 1e9, total: 20e9, alerts: true }
  for (const now of [0, 60000, 120000, 180000, 240000]) {
    const r = sample(disk, 1, now)
    assert.equal(r.alert, now === 180000)
    disk = r.disk
  }
  assert.equal(sample(disk, 2e9, 260000).disk.lowSince, null)
  assert.equal(sample(disk, 1, 86400000).alert, false)
  const { rank } = require('../app/space-plan')
  const account = { id: 'a', owner: 'Personal', maxFile: 4e9 }
  const report = { space: { a: { free: 9e9, checked: 1000 } } }
  assert(rank([account], 6e9, report, 1000, 3e9)[0].fits)
  assert(!rank([account], 6e9, report, 1000, 5e9)[0].fits)
})
test('PC care · startup ownership, intervening change and conflict block undo', async (t) => {
  const { db, root, folder } = fixture(t)
  const link = p.join(folder, 'demo.lnk')
  let owned = false
  const action = require('../app/maintenance').startup({
    db,
    root,
    directory: async () => folder,
    owner: async () => owned,
    move: async (from, to) => fs.renameSync(from, to),
  })
  fs.writeFileSync(link, 'dummy')
  const [x] = (await action({ action: 'list' })).items
  const disable = { action: 'disable', id: x.name, identity: x.identity, hash: x.hash }
  await assert.rejects(action(disable))
  owned = true
  await action(disable)
  assert.equal(fs.existsSync(link), false)
  const j = db.list('startup')[0]
  const undo = { action: 'restore', id: j.id }
  fs.writeFileSync(link, 'occupied')
  await assert.rejects(action(undo), /occupied/)
  fs.unlinkSync(link)
  await action(undo)
  assert.equal(digest(link), x.hash)
  await action(disable)
  const changed = db.list('startup')[0]
  fs.writeFileSync(changed.target, 'different')
  await assert.rejects(action({ action: 'restore', id: changed.id }))
  assert(!fs.existsSync(link))
})
test('PC care · review excludes raw matches and Docker environment data', (t) => {
  const { db, root, folder } = fixture(t)
  const { reviewHistory, dockerRows } = require('../app/maintenance')
  const path = p.join(folder, 'chat.log')
  fs.writeFileSync(path, 'token: synthetic-example, test@example.invalid')
  const input = { db, root, ...info(path) }
  const preview = reviewHistory(input)
  assert(!preview.includes('example'))
  assert.match(preview, /Credential labels · 1/)
  assert.match(preview, /Email addresses · 1/)
  assert.throws(() => reviewHistory({ ...input, preview: 'different', folder }))
  assert.equal(fs.readFileSync(reviewHistory({ ...input, preview, folder }), 'utf8'), preview)
  assert(
    !JSON.stringify(dockerRows({ Containers: [{ ID: 'x', State: 'stopped', Env: ['private'] }] })).includes(
      'private'
    )
  )
})
test('Inbox · header-only, native moves, trash consent, single use, restore and disconnect', async () => {
  const { EventEmitter } = require('node:events')
  const client = new EventEmitter()
  let moved = 0,
    reads = 0,
    folder
  const original = {
    uid: 1,
    envelope: { messageId: 'test', subject: 'Testing', from: [{ address: 'a@example.invalid' }] },
    size: 100,
    internalDate: new Date(),
    headers: Buffer.from('List-Unsubscribe: <https://example.invalid/out>'),
  }
  Object.assign(client, {
    capabilities: new Set(['MOVE', 'UIDPLUS']),
    close() {
      this.emit('close')
    },
    async connect() {},
    async list() {
      return ['Archive', 'Trash'].map((path) => ({ path, specialUse: '\\' + path }))
    },
    async mailboxOpen(path, { readOnly }) {
      folder = path
      if (!reads) assert(readOnly)
      return { uidValidity: 10n, exists: 1, readOnly }
    },
    async fetchAll(range, query) {
      assert(!query.source && !query.bodyParts)
      reads++
      return [{ ...original, uid: folder === 'INBOX' ? 1 : 2 }]
    },
    async messageMove(ids, dest, opts) {
      assert(opts.uid)
      moved++
      return { uidValidity: 10n, uidMap: new Map([[ids[0], dest === 'INBOX' ? 1 : 2]]) }
    },
  })
  const box = require('../app/inbox')((opts) => {
    assert(opts.tls.rejectUnauthorized && opts.secure && opts.port === 993)
    return client
  })
  const req = box.request
  const s = await req({
    action: 'connect',
    user: 'test',
    host: 'imap.example.invalid',
    password: 'fake-app-password',
  })
  assert(!JSON.stringify(s).includes('fake-app-password'))
  assert.equal(s.rows[0].unsubscribe, 'https://example.invalid/out')
  const dest = await req({ action: 'destination', token: s.token, uid: 1 })
  assert.equal(dest.url, 'https://example.invalid/out')
  const approved = { action: 'handoff', token: s.token, id: dest.id }
  assert.equal(await req(approved), dest.url)
  await assert.rejects(req(approved))
  const trash = await req({ action: 'review', token: s.token, ids: [1], folder: 'Trash' })
  const unapproved = { action: 'move', token: s.token, id: trash.id }
  await assert.rejects(req(unapproved))
  await assert.rejects(req({ ...unapproved, consent: true }))
  assert.equal(moved, 0)
  const review = await req({ action: 'review', token: s.token, ids: [1], folder: 'Archive' })
  const move = { action: 'move', token: s.token, id: review.id }
  const after = await req(move)
  await assert.rejects(req(move))
  assert.equal(after.rows.length, 0)
  const undo = await req({ action: 'review', token: after.token, undo: after.undo[0].id })
  const restored = await req({ action: 'move', token: after.token, id: undo.id })
  assert.equal(restored.rows[0].uid, 1)
  assert.equal(moved, 2)
  const changed = await req({ action: 'review', token: restored.token, ids: [1], folder: 'Archive' })
  original.size++
  await assert.rejects(req({ action: 'move', token: restored.token, id: changed.id }))
  assert.equal(moved, 2)
  assert.equal(await req({ action: 'status' }), null)
})
test('Studio · OCR lines produce bounded suggestions and never retain recognized text', async (t) => {
  const { textMasks } = require('../app/pixels')
  const tsv =
    '5\t1\t1\t1\t1\t1\t10\t21\t85\t19\t90\tEmail\n5\t1\t1\t1\t1\t2\t100\t21\t120\t19\t90\tfoo@example.invalid'
  assert.deepEqual(textMasks(tsv), [[4, 16, 222, 29]])
  const { folder, root } = fixture(t)
  const path = p.join(folder, 'image.png')
  fs.copyFileSync(p.join(__dirname, 'sample.png'), path)
  const masks = await require('../app/studio').processJob({
    root,
    items: [info(path)],
    options: { mode: 'Suggest masks', buffer: fs.readFileSync(path) },
  })
  assert(!masks.unavailable.includes('Text detection'))
  if (process.platform !== 'win32') assert(masks.unavailable.includes('Face detection'))
})
test('Cloud space · full stream readback, incomplete reads and concurrent revisions', async () => {
  const { compare } = require('../app/remote-review')
  let calls = 0,
    change = false,
    second = 'same'
  const deps = {
    notify() {},
    remote: (id, path) => path,
    async run(args, opts, stdin, sink) {
      if (args[0] === 'lsjson')
        return JSON.stringify({ ID: args[1], Size: 4, ModTime: change && ++calls > 2 ? 'after' : 'before' })
      assert.equal(args[0], 'cat')
      const bytes = Buffer.from(args[1] === 'b' ? second : 'same')
      sink(bytes.subarray(0, 2))
      sink(bytes.subarray(2))
    },
  }
  const input = { id: 'x', paths: ['a', 'b'], size: 4 }
  assert((await compare(deps, input)).match)
  second = 'diff'
  assert(!(await compare(deps, input)).match)
  second = 'bad'
  await assert.rejects(compare(deps, input), /Incomplete/)
  second = 'same'
  change = true
  await assert.rejects(compare(deps, input), /version changed/)
})
test(
  'Planner · pause one mount, recheck space, serialize upload and remount on failure',
  { skip: process.platform === 'win32' },
  async (t) => {
    const { folder, db, root } = fixture(t)
    fs.mkdirSync(p.join(root, 'Disk'))
    const original = p.join(folder, 'movie.mov')
    fs.writeFileSync(original, 'generated')
    const account = { id: 'a', name: 'Account', grant: 'one', owner: 'Personal' }
    db.put('accounts', account)
    let mounted = true,
      instance = 1,
      free = 12e9,
      pending = 0
    const events = []
    const drive = {
      mountedLetter: () => (mounted ? 'F:' : null),
      mountId: () => instance,
      mounted: () => mounted,
      active: () => false,
      status: () => ({ pending }),
      async capacity() {
        return {
          pending,
          letter: this.mountedLetter(),
          space: { a: { free: mounted ? 12e9 : free, checked: Date.now() } },
        }
      },
      async eject() {
        assert(mounted)
        events.push('eject')
        mounted = false
      },
      async connect() {
        assert(!mounted)
        events.push('connect')
        mounted = true
        instance++
      },
      async upload(args) {
        assert(!mounted)
        events.push('upload')
        return 'Floppy Archive/' + args.planned + '/' + args.output
      },
    }
    const manager = require('../app/storage')({
      db,
      root,
      drive,
      settings: () => ({}),
      test: root,
      notify() {},
      run: async () => ({ hash: digest(original) }),
    })
    const [volume] = await manager.volumes()
    const review = () => manager.reviewPlan({ volume: volume.id, id: 'a', items: [info(original)] })
    const old = await review()
    instance++
    await assert.rejects(manager.place(old), /Mount changed/)
    pending = 1
    await assert.rejects(review(), /Space/)
    pending = 0
    free = 0
    await assert.rejects(manager.place(await review()), /Space/)
    free = 12e9
    await manager.place(await review())
    assert.deepEqual(events, ['eject', 'connect', 'eject', 'upload', 'connect'])
    assert.equal(fs.readFileSync(original, 'utf8'), 'generated')
  }
)
test('Privacy · browser usage exposes only metadata for permitted profiles', (t) => {
  const { folder, db } = fixture(t)
  const base = p.join(folder, 'Microsoft/Edge/User Data/Default')
  fs.mkdirSync(p.join(base, 'Network'), { recursive: true })
  fs.writeFileSync(p.join(base, 'History'), 'hidden example')
  fs.writeFileSync(p.join(base, 'Network/Cookies'), 'hidden cookie')
  const read = () => require('../app/care').browserProfiles(db, folder, folder)
  assert.equal(read().length, 2)
  assert(!JSON.stringify(read()).includes('hidden'))
  db.put('settings', { id: 'user', exclude: [p.join(base, 'Network')] })
  assert.deepEqual(
    read().map((x) => x.kind),
    ['History']
  )
})
test('PDF forms · enumerate text and checkbox fields and verify a flattened copy', async (t) => {
  const { folder, root } = fixture(t)
  const { PDFDocument } = require('../app/assets/studio.cjs').pdf
  const doc = await PDFDocument.create(),
    page = doc.addPage()
  doc.getForm().createTextField('Date').addToPage(page, { x: 24, y: 70, width: 150, height: 25 })
  doc.getForm().createCheckBox('Done').addToPage(page, { x: 24, y: 140, width: 20, height: 20 })
  const path = p.join(folder, 'form.pdf')
  fs.writeFileSync(path, await doc.save())
  const run = (options) => require('../app/studio').processJob({ items: [info(path)], root, folder, options })
  const fields = await run({ mode: 'Form fields' })
  assert.deepEqual(
    fields.map((x) => x.box),
    [false, true]
  )
  const copy = await run({ mode: 'Fill fields', fields: JSON.stringify({ Date: '2026-12-31', Done: true }) })
  assert.equal((await PDFDocument.load(fs.readFileSync(copy.target))).getForm().getFields().length, 0)
})
test('W4 · a direct pin reserves offline bytes, resumes and checks the provider again before release', async (t) => {
  const { root, db } = fixture(t)
  const body = Buffer.from('independent snapshot')
  const account = { id: 'a', name: 'Photos', grant: 'first' }
  db.put('accounts', account)
  db.put('settings', { id: 'user', budget: body.length / 2 ** 30 })
  let fault = true,
    changed = false,
    version = 'first'
  const direct = require('../app/transfers')({
    root,
    db,
    remote: (_id, path) => 'a:' + path,
    notify() {},
    run: async (args, _options, _input, stream) => {
      if (args[0] === 'lsjson') return JSON.stringify({ ID: version, Size: body.length })
      if (fault) throw Error('Network unavailable')
      if (typeof stream === 'function') return stream(changed ? Buffer.alloc(body.length) : body)
      return body
    },
  })
  const input = { id: 'a', path: 'Trips/still.png' }
  await assert.rejects(direct.pin(input), /Network unavailable/)
  const [job] = db.list('transfers')
  assert(job.pin && !fs.existsSync(job.target))
  await assert.rejects(direct.pin({ ...input, path: 'other.png' }), /budget/)
  assert.equal(db.list('transfers').length, 1)
  fault = false
  await direct.resume(job)
  assert.equal(db.list('transfers').length, 0)
  const snapshot = db.get('activity', job.id)
  assert.equal(snapshot.type, 'Offline')
  assert.equal(snapshot.accountName, account.name)
  assert.equal(snapshot.version, job.version)
  assert.equal(snapshot.target, p.join(root, 'Offline', 'still.png'))
  assert.deepEqual(fs.readFileSync(snapshot.target), body)
  await direct.verifyPin(snapshot)
  db.put('settings', { id: 'user', budget: 1 })
  await assert.rejects(direct.pin(input), /already saved/)
  changed = true
  await assert.rejects(direct.verifyPin(snapshot), /readback changed/)
  version = 'replaced'
  await assert.rejects(direct.verifyPin(snapshot), /version changed/)
  db.put('accounts', { ...account, grant: 'other' })
  await assert.rejects(direct.verifyPin(snapshot), /original account/)
  assert.deepEqual(fs.readFileSync(snapshot.target), body)
})
test('W7 · file explanations use directory boundaries and distinguish locked caches and virtual disks', () => {
  const { explain } = require('../app/care')
  const path = p.resolve('user/cache')
  const roots = [{ name: 'Cache', owner: 'browser', path, review: true }]
  assert.match(explain(p.join(path, 'data'), roots, ['Browser']).rebuild, /Close browser/)
  assert.equal(explain(path + '-old/data', roots, []).tool, 'Unknown')
  assert.match(explain(p.join(path, 'ext4.vhdx'), roots, []).rebuild, /Virtual disk/)
})

test('Recovery mode · preserve queued writes, exclude from ranking and refuse mode changes with unsent edits', async (t) => {
  const { db, root, folder } = fixture(t)
  const a = {
    id: 'a',
    name: 'Account',
    grant: 'same',
    owner: 'Personal',
    provider: 'Dropbox',
    recoveryOnly: true,
  }
  db.put('accounts', a)
  const path = p.join(folder, 'local.txt')
  fs.writeFileSync(path, 'saved')
  const queued = {
    id: 'queued',
    account: a.id,
    source: path,
    phase: 'Waiting',
    identity: info(path).identity,
    grant: a.grant,
  }
  db.put('uploads', queued)
  const queue = require('../app/uploads')({
    db,
    root,
    notify() {},
    remote: () => assert.fail(),
    run: () => assert.fail(),
  })
  await assert.rejects(queue.resumeUpload({ id: 'queued' }), /recovery-only/)
  assert(db.get('uploads', 'queued'))
  const plan = require('../app/space-plan')
  assert(!plan.rank([a], 5, { space: { a: { free: 5e9, checked: Date.now() } } })[0].fits)
  const drive = require('../app/cloud').drive({ db, root })
  for (const sub of ['vfs', 'vfsMeta'])
    fs.mkdirSync(p.join(root, 'Cache', sub, 'floppy'), { recursive: true })
  fs.writeFileSync(p.join(root, 'Cache', 'vfs', 'floppy', 'pending'), 'hello')
  fs.writeFileSync(
    p.join(root, 'Cache', 'vfsMeta', 'floppy', 'pending'),
    JSON.stringify({ Dirty: true, Size: 5, Rs: [{ Pos: 0, Size: 5 }] })
  )
  assert.throws(() => drive.recoveryMode({ id: a.id, grant: a.grant, enabled: false }), /Eject/)
  assert(db.get('accounts', a.id).recoveryOnly)
  assert.equal(drive.status().pending, 1)
})
test('Studio · HEIC needs a recognized brand, working reader and matching output dimensions', async () => {
  const { heicPreview } = require('../app/pixels')
  const png = fs.readFileSync(p.join(__dirname, 'sample.png'))
  const width = png.readUInt32BE(16),
    height = png.readUInt32BE(20)
  const bytes = Buffer.concat([Buffer.from([0, 0, 0, 20]), Buffer.from('ftypmif10000heic')])
  const decode = async () => png
  await assert.rejects(heicPreview(Buffer.alloc(20), width, height, decode), /Invalid HEIC/)
  await assert.rejects(heicPreview(bytes, width + 1, height, decode), /dimensions/)
  await assert.rejects(
    heicPreview(bytes, width, height, async () => {
      throw Error('Missing codec')
    }),
    /Missing codec/
  )
  assert.deepEqual(await heicPreview(bytes, width, height, decode), png)
  bytes.write('avif', 16)
  await assert.rejects(heicPreview(bytes, width, height, decode), /compatible/)
})
test('Image cleanup · keep enclosed foreground, even out shadows and preserve ink', () => {
  const { removeBorder, cleanPaper } = require('../app/retouch')
  const frame = { width: 64, height: 32, data: new Uint8ClampedArray(64 * 32 * 4).fill(255) }
  const at = (x, y) => (y * 64 + x) * 4
  const fill = (x, y, c) => frame.data.fill(c, at(x, y), at(x, y) + 3)
  for (let y = 8; y < 24; y++)
    for (let x = 8; x < 24; x++) if (x === 8 || x === 23 || y === 8 || y === 23) fill(x, y, 0)
  removeBorder(frame)
  assert.equal(frame.data[at(63, 31) + 3], 0)
  assert.equal(frame.data[at(10, 10) + 3], 255)
  frame.data.fill(255)
  for (let y = 0; y < 32; y++) for (let x = 0; x < 64; x++) fill(x, y, 140 + x)
  fill(15, 10, 0)
  cleanPaper(frame)
  assert.equal(frame.data[at(15, 10)], 0)
  assert(frame.data[at(8, 10)] > 235)
  assert(frame.data[at(56, 10)] > 235)
})
test('Project review · ambiguous locks, untracked files and active toolchains protect dependencies', (t) => {
  const { folder } = fixture(t)
  const { project } = require('../app/care')
  const dir = p.join(folder, 'project')
  fs.mkdirSync(dir)
  const write = (name) => fs.writeFileSync(p.join(dir, name), 'fixture')
  write('pyproject.toml')
  assert.equal(project(dir, []).eligible, false)
  write('uv.lock')
  assert.match(project(dir, ['python3']).reason, /Build activity/)
  write('poetry.lock')
  assert.match(project(dir, []).reason, /ambiguous/)
  const cargo = p.join(folder, 'cargo')
  fs.mkdirSync(cargo)
  for (const name of ['Cargo.toml', 'Cargo.lock']) fs.writeFileSync(p.join(cargo, name), 'fixture')
  assert.match(project(cargo, ['rustc']).reason, /Build activity/)
  assert.equal(project(cargo, []).eligible, false)
  if (process.platform === 'darwin') {
    const run = (...args) =>
      require('child_process').execFileSync('/usr/bin/git', ['-c', 'core.hooksPath=/dev/null', ...args], {
        cwd: cargo,
        stdio: 'ignore',
        env: { ...process.env, GIT_CONFIG_NOSYSTEM: '1', GIT_CONFIG_GLOBAL: '/dev/null' },
      })
    run('init', '--quiet')
    run('add', 'Cargo.toml', 'Cargo.lock')
    run('-c', 'user.name=Fixture', '-c', 'user.email=test@example.invalid', 'commit', '-m', 'Fixture')
    assert.equal(project(cargo, []).tool, 'Rust')
    fs.writeFileSync(p.join(cargo, 'Cargo.lock'), 'changed')
    assert.equal(project(cargo, []).eligible, false)
  }
})
