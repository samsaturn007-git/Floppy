const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const crypto = require('node:crypto')
const { Readable } = require('node:stream')
const { latest, select, validate, save } = require('../app/updates')
const { privateKey, publicKey } = crypto.generateKeyPairSync('ed25519')
const bytes = Buffer.from('installer fixture')
const item = {
  platform: 'windows',
  asset: 'Floppy-Setup-x64.exe',
  tag: 'v1.1.0-windows-rc.10',
  build: '1.1.0.15',
  bytes: bytes.length,
  sha256: crypto.hash('sha256', bytes),
}
const pkg = { version: '1.1.0-rc.5', windowsVersion: '1.1.0.10' }
const release = (tag = item.tag) => ({
  tag_name: tag,
  draft: false,
  assets: [item.asset, 'Floppy-Update.json'].map((name) => ({ name, size: bytes.length, state: 'uploaded' })),
})
function signed(value) {
  const data = Buffer.from(JSON.stringify(value))
  return {
    payload: data.toString('base64'),
    signature: crypto.sign(null, data, privateKey).toString('base64'),
  }
}
test('Updates select the newest complete public Windows release and sort RC numbers numerically', async () => {
  const current = 'v1.1.0-windows-rc.5'
  const skip = [
    { ...release('v4.0.0-windows'), draft: true },
    release(current),
    release('v1.0.0-windows'),
    release('v2.0.0-mac-rc.1'),
    { ...release('v3.0.0-windows'), assets: [] },
  ]
  assert.equal(select(skip, current), undefined)
  const valid = [...skip, release('v1.1.0-windows-rc.9'), release()]
  assert.equal(select(valid, current).tag_name, item.tag)
  assert.equal(select([...valid, release('v1.1.0-windows')], current).tag_name, 'v1.1.0-windows')
  const urls = []
  assert.deepEqual(
    await latest(pkg, publicKey, async (url) => {
      urls.push(url)
      return urls.length === 1 ? valid : signed(item)
    }),
    item
  )
  assert.equal(
    urls[1],
    'https://github.com/samsaturn007-git/Floppy/releases/download/' + item.tag + '/Floppy-Update.json'
  )
})
test('Updates reject wrong keys, altered payloads, platform mixups, substitutions and rollbacks', () => {
  const validateEnvelope = (e) => validate(e, release(), publicKey, pkg.windowsVersion)
  assert.throws(() =>
    validate(signed(item), release(), crypto.generateKeyPairSync('ed25519').publicKey, pkg.windowsVersion)
  )
  assert.throws(() => validateEnvelope({ ...signed(item), payload: Buffer.from('{}').toString('base64') }))
  for (const patch of [
    { tag: 'v9.0.0-windows' },
    { platform: 'mac' },
    { asset: 'another.exe' },
    { build: pkg.windowsVersion },
    { bytes: 12 },
    { sha256: 'broken' },
  ])
    assert.throws(() => validateEnvelope(signed({ ...item, ...patch })))
})
test('Update downloads match the signed bytes and remove partial or altered installers', async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'Floppy-download-'))
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }))
  for (const bad of [bytes.subarray(1), Buffer.concat([bytes, bytes]), Buffer.alloc(bytes.length)]) {
    await assert.rejects(save(Readable.from([bad]), item, dir, () => {}))
    assert.deepEqual(fs.readdirSync(dir), [])
  }
  let pct = 0
  const file = await save(Readable.from([bytes]), item, dir, (x) => (pct = x))
  assert.equal(pct, 100)
  assert.deepEqual(fs.readFileSync(file), bytes)
  await assert.rejects(save(Readable.from([bytes]), item, dir, () => {}))
  assert.deepEqual(fs.readFileSync(file), bytes)
})
