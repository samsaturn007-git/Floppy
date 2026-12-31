const test = require('node:test'),
  assert = require('node:assert/strict'),
  p = require('path'),
  os = require('os'),
  fs = require('fs'),
  crypto = require('crypto'),
  { Worker } = require('worker_threads')
const cp = require('child_process')
function setup(t) {
  const root = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-engine-'))
  const inbox = p.join(root, 'Inbox'),
    file = p.join(inbox, 'A.txt'),
    data = p.join(root, 'Floppy')
  fs.mkdirSync(inbox)
  fs.writeFileSync(file, 'hello')
  const worker = new Worker(p.resolve('app/engine.js'), {
    workerData: { root: data, stop: new Int32Array(new SharedArrayBuffer(4)) },
  })
  t.after(async () => {
    await worker.terminate()
    fs.rmSync(root, { recursive: true, force: true })
  })
  let seq = 0
  const run = (action, args = {}) =>
    new Promise((resolve, reject) => {
      const id = ++seq
      function onMessage(m) {
        if (m.id !== id) return
        worker.off('message', onMessage)
        if (m.error) reject(Error(m.error))
        else resolve(m.result)
      }
      worker.on('message', onMessage)
      worker.postMessage({ action, args, id })
    })
  return { run, root, inbox, file, data }
}
test('reviewed moves, undo, snapshot removal guards, and vault lock', async (t) => {
  const { run, root, inbox, file } = setup(t)
  const [j] = await run('organize', { changes: [{ path: file, folder: 'Docs', name: 'Notes.txt' }] })
  assert.ok(!fs.existsSync(file))
  await run('undo', j)
  assert.ok(fs.existsSync(file))
  const [copy] = await run('offline', { paths: [file] })
  fs.writeFileSync(file, 'updated')
  await assert.rejects(run('checkOfflineRemoval', copy), /Original changed/)
  assert.equal(fs.readFileSync(copy.target, 'utf8'), 'hello')
  const path = p.join(root, 'Vault'),
    kit = p.join(root, 'Test.floppykit')
  await run('connect', { path, kit, type: 'New Vault' })
  const [receipt] = await run('copy', { paths: [file], folder: path })
  const [item] = await run('vault', { path })
  assert.ok(!item.key)
  assert.equal((await run('vaultPreview', { path, id: item.id })).text, 'updated')
  await run('lock', { path })
  await assert.rejects(run('vault', { path }))
  await run('unlock', { path, kit })
  const restored = await run('restore', { id: receipt.id, folder: inbox })
  assert.equal(fs.readFileSync(restored, 'utf8'), 'updated')
  assert.notEqual(restored, file)
})
test('watcher skips existing files and waits for two consistent scans', async (t) => {
  const { run, inbox } = setup(t)
  await run('addJob', { mode: 'Watch Downloads', path: inbox })
  const file = p.join(inbox, 'new.txt')
  fs.writeFileSync(file, 'a')
  await run('tick')
  fs.writeFileSync(file, 'another revision')
  await run('tick')
  assert.deepEqual((await run('state')).jobs[0].candidates, [])
  await run('tick')
  const j = (await run('state')).jobs[0]
  assert.deepEqual(
    j.candidates.map((x) => x.path),
    [file]
  )
  await run('editJob', { id: j.id, clear: true })
  await run('tick')
  assert.deepEqual((await run('state')).jobs[0].candidates, [])
})
test('stdio agent does not expose paths and revocation blocks access', async (t) => {
  const { run, root, inbox, data } = setup(t)
  await run('state')
  const db = require('../app/state')(data),
    id = crypto.hash('sha256', 'temporary')
  db.put('grants', { id, path: inbox, expires: Date.now() + 900000 })
  function list() {
    const input = JSON.stringify({ id: 1, method: 'tools/call', params: { name: 'scan' } }) + '\n'
    return JSON.parse(
      cp.execFileSync(process.execPath, ['app/agent.js'], {
        input,
        env: { ...process.env, LOCALAPPDATA: root, FLOPPY_GRANT: 'temporary' },
      })
    )
  }
  const result = JSON.parse(list().result.content[0].text)
  assert.deepEqual(Object.keys(result[0]), ['id', 'bytes'])
  assert.equal(result[0].bytes, 5)
  db.drop('grants', id)
  assert.ok(list().error)
  db.close()
})
test('matches Mac exclusions for hard links, empty files and repeated candidates', async (t) => {
  const { run, inbox, file } = setup(t)
  fs.linkSync(file, p.join(inbox, 'Another hard link.txt'))
  fs.writeFileSync(p.join(inbox, 'Independent.txt'), 'hello')
  for (const n of ['Empty1', 'Empty2']) fs.writeFileSync(p.join(inbox, n), '')
  const { items } = await run('scan', { path: inbox })
  assert.deepEqual(await run('duplicates', { files: [...items, ...items] }), [])
  await assert.rejects(run('organize', { changes: [{ path: file, folder: 'Docs', name: 'A.txt' }] }))
  assert.equal(fs.readFileSync(file, 'utf8'), 'hello')
})
test('a stale reviewed file cannot be moved, recycled or compared as a duplicate', async (t) => {
  const { run, inbox, file } = setup(t)
  fs.writeFileSync(p.join(inbox, 'Other.txt'), 'hello')
  const { items } = await run('scan', { path: inbox })
  const [group] = await run('duplicates', { files: items })
  assert.equal(group.length, 2)
  const reviewed = group.find((x) => x.path === file)
  fs.renameSync(file, file + '.old')
  fs.writeFileSync(file, 'hello')
  assert.deepEqual(await run('duplicates', { files: group }), [])
  await assert.rejects(run('trashCheck', { path: file, reviewed: reviewed.identity }))
  await assert.rejects(run('organize', { changes: [{ ...reviewed, folder: 'Docs' }] }))
  assert.ok(fs.existsSync(file))
})
test('Recently Deleted only exposes unlocked vault entries and supports Put Back', async (t) => {
  const { run, file, root } = setup(t)
  const path = p.join(root, 'Private'),
    kit = p.join(root, 'Recovery.floppykit')
  await run('connect', { path, kit, type: 'New Vault' })
  await run('copy', { paths: [file], folder: path })
  const [entry] = await run('vault', { path })
  await run('vaultAction', { path, ids: [entry.id], action: 'delete' })
  const [deleted] = (await run('state')).vaultDeleted
  assert.equal(deleted.id, entry.id)
  assert.equal(deleted.source, p.basename(file))
  assert.equal(deleted.key, undefined)
  await run('lock', { path })
  assert.deepEqual((await run('state')).vaultDeleted, [])
  await run('unlock', { path, kit })
  await run('vaultAction', { path, ids: [deleted.id], action: 'restore' })
  assert.deepEqual((await run('state')).vaultDeleted, [])
  await run('vaultAction', { path, ids: [entry.id], action: 'verify' })
})
test('Explorer selection preserves explicit scope and excludes unsafe files', async (t) => {
  const { run, root, inbox, file } = setup(t)
  const sibling = p.join(inbox, 'B.txt'),
    other = p.join(root, 'C.txt')
  for (const x of [sibling, other]) fs.writeFileSync(x, 'other')
  const result = await run('selection', { paths: [file] })
  assert.deepEqual(
    result.files.map((x) => x.path),
    [file]
  )
  for (const paths of [[file, other], [inbox], [file, file], []])
    await assert.rejects(run('selection', { paths }))
  await run('connect', { path: inbox, type: 'Sync' })
  await assert.rejects(run('selection', { paths: [sibling] }), /synced folders/)
})
test('JPEG copies preserve previous exports, reject invalid limits and require a current original', async (t) => {
  const { run, inbox } = setup(t)
  const path = p.join(inbox, 'Image.png')
  fs.copyFileSync('tests/sample.png', path)
  const [x] = await run('files', { paths: [path] })
  const input = Buffer.from(await run('photoInput', x))
  const { staticPhoto } = require('../app/image-export')
  assert.ok(staticPhoto(input, 'png'))
  const oversized = Buffer.from(input)
  oversized.writeUInt32BE(48000001, 16)
  assert.ok(!staticPhoto(oversized, 'png'))
  const animated = Buffer.from(input)
  animated.write('acTL', 37)
  assert.ok(!staticPhoto(animated, 'png'))
  const buffer = fs.readFileSync('../Sources/Floppy/Resources/Aurora.jpg')
  assert.ok(staticPhoto(buffer, 'jpg'))
  assert.ok(!staticPhoto(buffer.subarray(0, 12), 'jpg'))
  const job = { path, identity: x.identity, limit: 1000000, buffer }
  await assert.rejects(run('exportImage', { ...job, limit: 100000 }), /limit exceeded/)
  await assert.rejects(run('exportImage', { ...job, buffer: input }), /Invalid JPEG/)
  const first = await run('exportImage', job)
  const second = await run('exportImage', job)
  assert.notEqual(first, second)
  assert.deepEqual(fs.readFileSync(first), buffer)
  assert.deepEqual(fs.readFileSync(second), buffer)
  assert.deepEqual(fs.readFileSync(path), input)
  fs.appendFileSync(path, 'changed')
  await assert.rejects(run('exportImage', job), /changed/)
})
test('Library · collections clear on revoke, favorites recheck identity and undo never overwrites', async (t) => {
  const { run, root, inbox, file } = setup(t)
  const folder = p.join(root, 'Favorite')
  fs.mkdirSync(folder)
  await run('connect', { path: folder, type: 'Folder' })
  const items = await run('files', { paths: [file] })
  await run('collection', { path: inbox, items, name: 'Documents' })
  await run('shelf', { items })
  assert.equal((await run('state')).collections.length, 1)
  const args = { folder, items, moveFiles: true }
  const confirmed = await run('favoriteReview', args)
  const occupied = p.join(folder, 'A.txt')
  fs.writeFileSync(occupied, 'occupied')
  await assert.rejects(run('favoriteReview', { ...args, confirmed }))
  fs.unlinkSync(occupied)
  const [j] = await run('favoriteReview', { ...args, confirmed })
  assert.equal((await run('state')).shelf[0].path, occupied)
  fs.writeFileSync(file, 'changed')
  await assert.rejects(run('undo', j))
  assert.equal(fs.readFileSync(file, 'utf8'), 'changed')
  fs.unlinkSync(file)
  await run('undo', j)
  assert.equal(fs.readFileSync(file, 'utf8'), 'hello')
  await run('forgetLibrary', { path: inbox })
  const next = await run('state')
  assert.deepEqual(next.shelf, [])
  assert.deepEqual(next.collections, [])
})
test('Explorer folders · review before scanning, refuse replaced directories, collisions and mixed organization roots', async (t) => {
  const { run, root, inbox, file } = setup(t)
  const other = p.join(root, 'other.txt')
  fs.writeFileSync(other, 'text')
  const { directory } = await run('selection', { paths: [inbox], quick: true })
  assert.equal(directory.path, inbox)
  const current = await run('state')
  assert.equal(current.history?.length || 0, 0)
  const batch = await run('selection', { paths: [file, other], quick: true })
  assert.equal(batch.folder, undefined)
  assert.equal(batch.files.length, 2)
  await assert.rejects(run('selection', { paths: Array(21).fill(file), quick: true }), /20 local/)
  await assert.rejects(run('makeFolder', { ...directory, name: '../escape' }))
  await assert.rejects(run('makeFolder', { ...directory, name: 'COM1' }))
  const target = await run('makeFolder', { ...directory, name: 'Review' })
  assert.equal(target, p.join(inbox, 'Review'))
  await assert.rejects(run('makeFolder', { ...directory, name: 'Review' }), /already in use/)
  fs.renameSync(inbox, p.join(root, 'original'))
  fs.mkdirSync(inbox)
  await assert.rejects(run('makeFolder', { ...directory, name: 'Other' }), /changed/)
  assert.deepEqual(fs.readdirSync(inbox), [])
})
test('Verified stage · save elsewhere offline, never export incomplete, replaced or modified bytes', async (t) => {
  const { run, root, inbox, data } = setup(t)
  const db = require('../app/state')(data)
  t.after(() => db.close())
  const tmp = p.join(inbox, '.floppy-test.part')
  const body = Buffer.from('complete content')
  fs.writeFileSync(tmp, body)
  const { dev, ino } = fs.lstatSync(tmp, { bigint: true })
  const id = 'offline-recovery'
  const j = {
    id,
    identity: [dev, ino].join(':'),
    tmp,
    path: 'remote/name.txt',
    target: p.join(inbox, 'name.txt'),
    offset: body.length,
    size: body.length,
    prefix: crypto.createHash('sha256').update(body).digest('hex'),
  }
  const save = () => run('saveDownload', { id, folder: root })
  db.put('transfers', j)
  await assert.rejects(save(), /fully verified/)
  db.put('transfers', { ...j, verified: true, offset: 1 })
  await assert.rejects(save(), /fully verified/)
  db.put('transfers', { ...j, verified: true })
  fs.writeFileSync(tmp, Buffer.alloc(body.length))
  await assert.rejects(save(), /Readback/)
  assert(!fs.existsSync(p.join(root, 'name.txt')))
  fs.writeFileSync(tmp, body)
  fs.writeFileSync(p.join(root, 'name.txt'), 'existing')
  const result = await save()
  assert.equal(p.basename(result.target), 'name (2).txt')
  assert.deepEqual(fs.readFileSync(result.target), body)
  assert.equal(fs.readFileSync(p.join(root, 'name.txt'), 'utf8'), 'existing')
  assert.deepEqual(fs.readFileSync(tmp), body)
  assert(db.get('transfers', id).verified)
  fs.renameSync(tmp, tmp + '.old')
  fs.writeFileSync(tmp, body)
  await assert.rejects(save(), /Staging file changed/)
})
