const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  crypto = require('node:crypto')
const assert = require('node:assert/strict'),
  cp = require('node:child_process')
const { Vault, send, receive } = require('../app/crypto')
const { digest } = require('../app/files')
const root = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-interop-'))
const at = (name) => p.join(root, name)
try {
  const bin = p.resolve('../.build/release')
  const exe = at('test-interop')
  cp.execFileSync('xcrun', [
    'swiftc',
    '-swift-version',
    '5',
    '-I',
    bin,
    p.join(bin, 'Core.o'),
    'tests/Interop.swift',
    '-o',
    exe,
  ])
  const names = ['Zero.txt', 'Résumé.txt', 'Large.dat']
  for (const [i, name] of names.entries())
    fs.writeFileSync(at(name), crypto.randomBytes([0, 1048581, 33554433][i]))
  for (const n of ['MacOutput', 'WindowsOutput']) fs.mkdirSync(at(n))
  cp.execFileSync(exe, ['create', root])
  const mac = new Vault(at('MacVault'), at('Mac.floppykit'))
  assert.equal(mac.items.length, 3)
  for (const item of mac.items) {
    const file = mac.restore(item, at('WindowsOutput'))
    assert.equal(digest(file), digest(at(p.basename(file))))
  }
  const packages = JSON.parse(fs.readFileSync(at('mac.json')))
  for (const pkg of packages)
    assert.equal(digest(receive(at(pkg.object), at('WindowsOutput'), pkg.code)), digest(at(pkg.name)))
  console.log('PASS Mac to Windows code · 3 vault entries and 3 share packages')
  const windows = Vault.create(at('WindowsVault'), at('Windows.floppykit'))
  const shares = names.map((name) => {
    windows.store(at(name), 'Documents/' + name)
    const { target, code } = send(at(name), root)
    return { name, object: p.basename(target), code }
  })
  fs.writeFileSync(at('windows.json'), JSON.stringify(shares))
  cp.execFileSync(exe, ['verify', root])
  console.log('PASS Windows code to Mac · 3 vault entries and 3 share packages')
} finally {
  fs.rmSync(root, { recursive: true, force: true })
}
