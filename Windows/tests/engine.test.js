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
