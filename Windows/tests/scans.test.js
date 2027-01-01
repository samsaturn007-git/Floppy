const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const { scan } = require('../app/files')
const freeSpace = require('../app/free-space')
function fixture(t) {
  const root = fs.mkdtempSync(path.join(fs.realpathSync(os.tmpdir()), 'floppy-scans-'))
  const home = path.join(root, 'home'),
    folder = path.join(home, 'work')
  fs.mkdirSync(folder, { recursive: true })
  fs.writeFileSync(path.join(folder, 'file.txt'), 'example')
  const db = require('../app/state')(path.join(root, 'database'))
  t.after(() => {
    db.close()
    fs.rmSync(root, { recursive: true, force: true })
  })
  return { root, home, folder, db, store: require('../app/snapshots')(db, home) }
}
test('Saved scans keep metadata only, bind comparisons to an inventory and invalidate changed folders', (t) => {
  const { folder, home, store, db } = fixture(t)
  const data = scan(folder)
  data.items[0].text = 'PRIVATE_OCR'
  data.items[0].thumbnail = 'PRIVATE_IMAGE'
  const id = 'Last folder'
  const old = store.save({ id, data })
  const token = store.save({ id, data })
  const groups = [
    [
      { ...data.items[0], hash: 'file-hash' },
      { ...data.items[0], hash: 'file-hash' },
    ],
  ]
  store.matches({ id, token: old, groups })
  assert.equal(store.restore({}).files.matches, undefined)
  store.matches({ id, token, groups })
  assert.doesNotMatch(JSON.stringify(db.list('snapshots')), /PRIVATE_/)
  assert.equal(store.restore({ requested: id, last: folder }).files.matches[0][0].hash, 'file-hash')
  assert.equal(store.restore({ requested: id, last: home }).files, undefined)
  db.put('settings', { id: 'user', duplicateSize: '1 MB' })
  assert.equal(store.restore({}).files.matches, undefined)
  db.put('settings', { id: 'user', exclude: [folder] })
  assert.equal(store.restore({}).files, undefined)
  db.put('settings', { id: 'user' })
  fs.renameSync(folder, folder + '-old')
  fs.mkdirSync(folder)
  assert.equal(store.restore({}).files, undefined)
})
test('Each scope reopens independently. Disconnected roots, vaults, excluded folders and disabled snapshots stay closed', (t) => {
  const { home, folder, store, db } = fixture(t)
  store.save({ id: 'Last folder', data: scan(folder) })
  store.save({ id: 'My files', data: { ...scan(folder), roots: [folder], root: home } })
  store.save({ id: 'This PC', data: scan(home) })
  store.save({ id: 'disk', data: scan(home, { disk: true }) })
  store.save({ id: 'apps', data: [{ name: 'App', size: 100, running: true }] })
  const options = { volume: home, personal: [folder] }
  assert.equal(store.restore(options).files.scope, 'This PC')
  for (const requested of ['Last folder', 'My files', 'This PC']) {
    const result = store.restore({ ...options, requested })
    assert.equal(result.files.scope, requested)
    assert.equal(result.apps[0].running, undefined)
    assert.equal(result.disk.root, home)
  }
  assert.equal(store.restore({ requested: 'My files', personal: [] }).files, undefined)
  db.put('locations', { type: 'Vault', id: folder, path: folder })
  assert.deepEqual(store.restore(options), {})
  store.clear()
  assert.equal(db.ids('snapshots').length, 0)
  db.put('settings', { id: 'user', snapshots: false })
  assert.equal(store.save({ id: 'disk', data: scan(home, { disk: true }) }), undefined)
  assert.deepEqual(store.restore(options), {})
})
test('Progress follows completed branches without revealing names. This PC avoids app data and dependencies', (t) => {
  const { home, folder } = fixture(t)
  for (const name of ['.git', 'node_modules', 'AppData']) {
    const dir = path.join(folder, name)
    fs.mkdirSync(dir)
    fs.writeFileSync(path.join(dir, 'unused.txt'), 'private')
  }
  const readings = []
  const result = scan(home, { personal: true, meter: (r) => readings.push(r) })
  assert.equal(result.items.length, 1)
  assert.equal(result.skipped, 3)
  assert.deepEqual(readings.at(-1), { files: 1, bytes: 7, skipped: 3, fraction: 1 })
  assert.doesNotMatch(JSON.stringify(readings), /file.txt|unused|work/)
  assert.ok(
    readings.every(
      (r, i) => r.fraction >= 0 && r.fraction <= 1 && (!i || readings[i - 1].fraction <= r.fraction)
    )
  )
  assert.throws(
    () =>
      scan(home, {
        meter() {
          throw Error('Cancelled')
        },
      }),
    /Cancelled/
  )
})
test('Free-space history preserves daily ranges and real gaps while expiring old readings', (t) => {
  const { db } = fixture(t)
  const add = (free, time) => freeSpace.sample(db, 'disk', free, time)
  const now = +new Date(2026, 8, 12, 12, 15)
  add(1000, now - 35 * 864e5)
  add(800, now - 2 * 864e5)
  add(450, now - 1800000)
  add(650, now - 600000)
  add(570, now)
  const read = (period) => freeSpace.read(db, 'disk', period, now).rows
  assert.equal(read('1 hr').length, 3)
  assert.equal(read('24 hrs').length, 2)
  assert.equal(read('7 days').length, 3)
  assert.equal(read('30 days').length, 2)
  const { low, high, free } = read('30 days').at(-1)
  assert.deepEqual({ low, high, free }, { low: 450, high: 650, free: 570 })
  assert.equal(freeSpace.read(db, 'other', '30 days', now).rows.length, 0)
})
