// Run only on a disposable Windows profile. Exercise the packaged broker over
// its real pipes. The provider is synthetic and never opens a network socket.
const assert = require('node:assert/strict')
const fs = require('node:fs'),
  p = require('node:path'),
  c = require('node:crypto'),
  os = require('node:os')
const wait = require('node:timers/promises').setTimeout
const bundle = p.resolve(process.argv[2]),
  app = p.join(bundle, 'resources/app/app')
assert.equal(process.platform, 'win32')
assert.equal(process.argv[3], '--disposable-profile')
const root = p.join(process.env.LOCALAPPDATA, 'Floppy')
assert(!fs.existsSync(root), 'Use an empty disposable Windows profile.')
fs.mkdirSync(root)
const out = fs.mkdtempSync(p.join(os.tmpdir(), 'floppy-broker-'))
const db = require(p.join(app, 'state'))(root)
const account = { id: 'synthetic', subject: c.randomBytes(32).toString('hex'), grant: c.randomUUID() }
db.put('accounts', account)
let archive
const bytes = c.randomBytes(4 * 1024 * 1024 + 139)
const version = c.hash('sha256', bytes)
let transferred = 0,
  otherTransferred = 0,
  fetches = 0
const other = db.put('accounts', {
  id: 'other',
  subject: c.randomBytes(32).toString('hex'),
  grant: c.randomUUID(),
})
const otherBytes = c.randomBytes(bytes.length),
  otherVersion = c.hash('sha256', otherBytes)
const manager = require(p.join(app, 'native-roots'))({
  db,
  root,
  bin: p.join(bundle, 'floppy-cloud.exe'),
  notify() {},
  async upload(x, hash) {
    assert(bytes.equals(fs.readFileSync(x.path)))
    assert.equal(hash, c.hash('sha256', bytes))
    archive = db.put('activity', {
      id: x.jobId,
      type: 'Verified upload',
      account: account.id,
      grant: account.grant,
      subject: account.subject,
      source: x.path,
      hash,
      size: bytes.length,
      remote: 'Floppy Archive/' + x.jobId + '/' + x.output,
    })
  },
  async recheck({ id }) {
    assert.equal(id, archive.id)
    assert.equal(c.hash('sha256', fs.readFileSync(archive.source)), archive.hash)
  },
  remote(id, path) {
    assert([account.id, other.id].includes(id))
    assert(['Fixture/Résumé.txt', 'Nested/Child/Readme.txt', archive?.remote].includes(path))
  },
  async run(args, options, input, binary) {
    const q = JSON.parse(input)
    if (args[0] === 'floppy-tree') {
      assert(['Nested', 'Nested/Child'].includes(q.Dir))
      return JSON.stringify(
        q.Dir === 'Nested' ? [{ Name: 'Child', IsDir: true }] : [{ Name: 'Readme.txt', Size: bytes.length }]
      )
    }
    assert.equal(args[0], 'floppy-range')
    if (args[1] === other.id + ':') {
      assert.equal(q.Subject, other.subject)
      if (!binary)
        return JSON.stringify({
          size: otherBytes.length,
          version: otherVersion,
          ...(q.Digest ? { digest: otherVersion } : {}),
        })
      assert.equal(q.Version, otherVersion)
      otherTransferred += q.Length
      return otherBytes.subarray(q.Offset, q.Offset + q.Length)
    }
    assert.equal(q.Subject, account.subject)
    const revision = archive && q.Path === archive.remote ? archive.hash : version
    if (!binary)
      return JSON.stringify({
        size: bytes.length,
        version: revision,
        ...(q.Digest ? { digest: c.hash('sha256', bytes) } : {}),
      })
    assert.equal(q.Version, revision)
    assert(q.Offset >= 0 && q.Length > 0 && q.Length <= 1048576 && q.Offset + q.Length <= bytes.length)
    transferred += q.Length
    fetches++
    return bytes.subarray(q.Offset, q.Offset + q.Length)
  },
})
const action = (op, args = {}) => manager.action({ op, id: account.id, grant: account.grant, ...args })
async function run() {
  const route = await action('enable')
  const second = (op, args = {}) => manager.action({ op, id: other.id, grant: other.grant, ...args })
  const route2 = await second('enable')
  assert.notEqual(route.folder, route2.folder)
  const item2 = await second('add', { path: 'Fixture/Résumé.txt' })
  const entry = await action('add', { path: 'Fixture/Résumé.txt' })
  assert.notEqual(item2.id, entry.id)
  assert.equal(manager.summaries().filter((x) => x.connected).length, 2)
  await assert.rejects(action('pin', { file: item2.id }))
  const ref = { file: entry.id },
    file = p.join(route.folder, entry.name)
  assert.equal(p.dirname(route.folder), root)
  assert.match(p.basename(route.folder), /^Cloud-[a-f0-9]{24}$/)
  assert.deepEqual(fs.readdirSync(route.folder), [entry.name])
  assert.equal((await fs.promises.stat(file)).size, bytes.length)
  await wait(1000)
  assert.equal(otherTransferred, 0, 'Second root requested a body during listing')
  assert.equal(transferred, 0, 'Metadata inspection requested the file body')
  const fh = await fs.promises.open(file, 'r')
  try {
    const part = Buffer.alloc(4096)
    const read = await fh.read(part, 0, part.length, 1048576)
    assert.equal(read.bytesRead, 4096)
    assert(part.equals(bytes.subarray(1048576, 1048576 + 4096)))
  } finally {
    await fh.close()
  }
  assert(transferred > 0)
  const pinned = await action('pin', ref)
  assert(pinned.pinVerified && pinned.pinned && pinned.bytes >= bytes.length)
  await assert.rejects(action('release', ref), /Unpin/)
  await action('rollback')
  assert(bytes.equals(await fs.promises.readFile(file)))
  assert(manager.enabled(other.id))
  assert(otherBytes.equals(await fs.promises.readFile(p.join(route2.folder, item2.name))))
  assert(otherTransferred >= otherBytes.length)
  assert.equal((await action('enable')).folder, route.folder)
  await action('unpin', ref)
  assert.equal((await action('release', ref)).bytes, 0)
  const before = transferred
  assert(bytes.equals(await fs.promises.readFile(file)))
  assert(transferred > before)
  const edit = await fs.promises.open(file, 'r+')
  try {
    const info = await edit.stat({ bigint: true })
    assert.equal(info.ino, BigInt.asUintN(64, BigInt(entry.fileId)))
    assert.equal(info.nlink, 1n)
    const block = Buffer.alloc(4096, 97)
    assert.equal((await edit.write(block, 0, 4096, 0)).bytesWritten, 4096)
    await edit.sync()
    block.copy(bytes)
  } finally {
    await edit.close()
  }
  for (let i = 0; i < 30 && manager.page(account).files[0].clean; i++) {
    await wait(100)
    await manager.track()
  }
  assert(!manager.page(account).files[0].clean, 'Missing native change notification')
  await assert.rejects(action('release', ref), /local changes/)
  const copy = await action('export', { ...ref, destination: out })
  assert(bytes.equals(await fs.promises.readFile(copy)))
  const saved = await action('saveVersion', ref)
  assert(saved.clean && saved.fileId === entry.fileId && saved.id !== entry.id)
  assert(!fs.existsSync(archive.source))
  assert.equal(saved.path, archive.remote)
  await action('link', { path: 'Nested' })
  for (let i = 0; i < 6 && manager.page(account).trees[0].phase === 'Scanning'; i++) await manager.track()
  assert.equal(manager.page(account).trees[0].phase, 'Complete')
  const linked = manager.page(account).files.find((x) => x.path === 'Nested/Child/Readme.txt')
  assert(linked.clean && linked.name === 'Nested/Child/Readme.txt')
  await action('pin', { file: linked.id })
  assert(bytes.equals(await fs.promises.readFile(p.join(route.folder, linked.name))))
  await action('rollback')
  assert(bytes.equals(await fs.promises.readFile(file)))
  const koffi = require(p.join(app, 'assets/koffi'))
  const unregister = koffi.load('cldapi.dll').func('int32_t CfUnregisterSyncRoot(str16)')
  assert.equal(unregister(route.folder), 0)
  await second('rollback')
  assert.equal(unregister(route2.folder), 0)
  console.log(
    'PASS two independent roots, same-name range isolation, metadata, ranges, pins, reopen, eviction, edit, export, verified version rebind, linked subfolder, rollback',
    {
      fetches,
      transferred,
      root,
      out,
    }
  )
}
run()
  .catch((e) => {
    console.error(e)
    process.exitCode = 1
  })
  .finally(async () => {
    await manager.close()
    db.close()
  })
