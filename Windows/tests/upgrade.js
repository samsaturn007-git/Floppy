// Run each phase in a separate runtime. Only the remote object is simulated.
// The actual journal, stage, publisher and receipts come from the selected build.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const p = require('node:path')
const { createHash } = require('node:crypto')
const [app, root, phase] = process.argv.slice(2)
assert(p.isAbsolute(app) && p.isAbsolute(root))
assert(['seed', 'upgrade', 'rollback', 'removed'].includes(phase))
assert(fs.existsSync(p.join(root, 'upgrade-fixture.flag')))
const db = require(p.join(app, 'state'))(root)
const body = Buffer.alloc(8 * 1024 * 1024 + 12345, 41)
body.fill(42, 8 * 1024 * 1024)
const hash = createHash('sha256').update(body).digest('hex')
const files = ['after-upgrade.bin', 'after-rollback.bin']
const run = async (args, _opts, _input, stream) => {
  if (args[0] === 'lsjson') return JSON.stringify({ ID: 'fixture-v1', Size: body.length })
  assert.equal(args[0], 'cat')
  if (typeof stream === 'function') return stream(body)
  const offset = Number(args[3])
  if (phase === 'seed' && offset) throw Error('Paused at boundary')
  if (phase !== 'seed') assert.equal(offset, 8 * 1024 * 1024)
  return body.subarray(offset, offset + Number(args[5]))
}
const manager = require(p.join(app, 'transfers'))({
  db,
  run,
  remote: (id, path) => 'fixture:' + path,
  notify: () => {},
})
function nativeUpgrade() {
  // Older versions store one active route. Exercise a disconnected profile
  // so that the downgrade never creates a second writer.
  const account = 'legacy',
    key = 'a'.repeat(64),
    file = 'b'.repeat(64)
  if (phase === 'seed') {
    const route = {
      id: 'current',
      account,
      enabled: false,
      key,
      grant: 'original',
      subject: 'c'.repeat(64),
      rootID: '51',
      volume: 'disk',
    }
    db.put('nativeRoute', route)
    db.put('nativeHistory', { ...route, id: account })
    db.put('nativeFiles', {
      id: file,
      route: key,
      fileId: '73',
      version: 'original',
      name: 'original.txt',
      path: 'original.txt',
      clean: true,
      pinned: true,
      size: 17,
      bytes: 17,
    })
    return
  }
  if (phase === 'upgrade') {
    const manager = require(p.join(app, 'native-roots'))({ db, root, notify() {} })
    assert(!manager.enabled())
    assert.equal(db.get('nativeRoute', 'current'), undefined)
    assert.equal(db.native(key).totals.pinned, 17)
  }
  assert.equal(db.get('nativeRoute', account).rootID, '51')
  assert.equal(db.get('nativeHistory', account).grant, 'original')
  assert.equal(db.get('nativeFiles', file).fileId, '73')
  assert(db.get('nativeFiles', file).pinned)
}
async function main() {
  nativeUpgrade()
  if (phase === 'seed') {
    assert.equal(db.list('transfers').length, 0)
    for (const path of files) {
      assert(!fs.existsSync(p.join(root, path)))
      await assert.rejects(manager.download({ id: 'fixture', path, folder: root }), /Paused at boundary/)
    }
    assert.equal(db.list('transfers').length, 2)
    for (const j of db.list('transfers')) {
      assert.equal(j.offset, 8 * 1024 * 1024)
      assert.equal(fs.statSync(j.tmp).size, j.offset)
    }
  } else {
    const n = phase === 'upgrade' ? 1 : 2
    if (phase !== 'removed') {
      const job = db.list('transfers').find((j) => j.path === files[n - 1])
      assert(job && p.dirname(job.tmp) === root && job.target === p.join(root, job.path))
      await manager.resume({ id: job.id })
    }
    assert.equal(db.list('transfers').length, 2 - n)
    for (const path of files.slice(0, n)) {
      const target = p.join(root, path)
      assert.deepEqual(fs.readFileSync(target), body)
      const receipts = db.list('activity').filter((j) => j.target === target)
      assert.equal(receipts.length, 1)
      assert.equal(receipts[0].hash, hash)
    }
  }
  console.log('PASS transfer and native journal fixture', phase)
}
main()
  .catch((e) => {
    console.error(e)
    process.exitCode = 1
  })
  .finally(() => db.close())
