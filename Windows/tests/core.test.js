const test = require('node:test'),
  assert = require('node:assert/strict'),
  cp = require('child_process'),
  fs = require('fs'),
  p = require('path'),
  os = require('os'),
  crypto = require('crypto')
const { Vault, send, receive } = require('../app/crypto'),
  { stamp, copy, move, scan, block, safe } = require('../app/files')
function setup(t) {
  const root = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-test-'))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))
  const file = p.join(root, 'Résumé.txt'),
    kit = p.join(root, 'Recovery.floppykit'),
    path = p.join(root, 'Vault')
  fs.writeFileSync(file, crypto.randomBytes(2 * block + 29))
  return { root, file, kit, path }
}
test('Ships with recovery support for existing Mac vaults', () => {
  const v = new Vault('../Samples/RestoreDrill/Vault', '../Samples/RestoreDrill/Sample.floppykit')
  assert.ok(v.items.length)
  v.restore(v.items[0])
})
test('Mac CLI and offline browser verify newly created vault, v1 and v2 packages', (t) => {
  const { root, file, kit, path } = setup(t)
  const v = Vault.create(path, kit),
    id = v.store(file),
    item = v.items[0]
  assert.deepEqual(fs.readFileSync(v.restore(item, root)), fs.readFileSync(file))
  const large = p.join(root, 'Large.dat')
  fs.writeFileSync(large, crypto.randomBytes(33 * block))
  const a = send(file, root),
    b = send(large, root)
  for (const [original, { target, code }] of [
    [file, a],
    [large, b],
  ]) {
    assert.deepEqual(fs.readFileSync(receive(target, root, code)), fs.readFileSync(original))
    assert.throws(() => receive(target, root, Buffer.alloc(32).toString('base64')))
  }
  if (process.platform === 'darwin' && fs.existsSync('../dist/floppy-recover'))
    cp.execFileSync('../dist/floppy-recover', [path, kit, '--verify'])
  cp.execFileSync(
    process.execPath,
    ['../Scripts/check-reader.mjs', path, kit, file, a.target, large, b.target],
    { input: a.code + '\n' + b.code }
  )
  v.update(id, 'delete')
  assert.ok(v.items[0].deleted)
  v.update(id, 'restore')
  fs.appendFileSync(p.join(path, id), 'extra')
  assert.throws(() => v.restore(item, root))
  v.update(id, 'delete')
  v.update(id, 'purge')
  assert.equal(v.items.length, 0)
})
test('Interrupted copy validates prefix and never overwrites', (t) => {
  const { root, file } = setup(t),
    target = p.join(root, 'out'),
    tmp = target + '.part',
    j = { source: file, tmp, target, identity: stamp(file) }
  assert.throws(() => copy(j, (n) => assert.ok(n < block)))
  assert.equal(fs.statSync(tmp).size, block)
  copy(j)
  assert.deepEqual(fs.readFileSync(target), fs.readFileSync(file))
  assert.throws(() => copy(j))
  assert.throws(() => move(file, target, j.identity, j.hash))
  assert.equal(scan(root, { shallow: true }).items.length, 2)
  for (const name of ['../a', '..', 'nul.txt', 'a:stream', 'c\\d', 'x.']) assert.throws(() => safe(name))
})
test('layout snapshots exclude secrets, support preview and rollback', (t) => {
  const { root, kit, path } = setup(t)
  const { layout, retained } = require('../app/layout')
  const v = Vault.create(path, kit)
  const before = process.env.APPDATA
  process.env.APPDATA = root
  t.after(() => {
    if (before) process.env.APPDATA = before
    else delete process.env.APPDATA
  })
  const folder = p.join(root, 'Code', 'User')
  fs.mkdirSync(folder, { recursive: true })
  const file = p.join(folder, 'settings.json')
  fs.writeFileSync(file, JSON.stringify({ 'editor.fontSize': 16, token: 'secret' }))
  layout(v, 'Code', 'save')
  const id = v.items[0].id
  assert.deepEqual(JSON.parse(v.read(id, 2048)), { 'editor.fontSize': 16 })
  fs.writeFileSync(file, JSON.stringify({ 'editor.fontSize': 18, token: 'kept' }))
  assert.equal(layout(v, 'Code', 'preview', id)[0].from, 18)
  layout(v, 'Code', 'apply', id)
  assert.deepEqual(JSON.parse(fs.readFileSync(file)), { 'editor.fontSize': 16, token: 'kept' })
  assert.equal(v.items.length, 2)
  assert.equal(retained(Array.from({ length: 55 }, (_, id) => ({ id, created: id * 86400 }))).size, 11)
})
