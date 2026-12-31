// Exercise the exact Electron ABI, native library, PowerShell bridge and file
// semantics from a portable package on a disposable local NTFS volume.
const assert = require('node:assert/strict'),
  fs = require('node:fs'),
  p = require('node:path')
const { execFileSync } = require('node:child_process')
const app = p.resolve(process.argv[2], 'resources/app/app')
const root = fs.mkdtempSync(p.join(process.env.LOCALAPPDATA, 'native-test-'))
const native = require(p.join(app, 'native'))
const files = require(p.join(app, 'files'))
function inspect(action, options = {}) {
  return execFileSync(
    p.join(process.env.SystemRoot, 'System32/WindowsPowerShell/v1.0/powershell.exe'),
    [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      fs.readFileSync(p.join(app, action === 'lockOwners' ? 'locks.ps1' : 'windows.ps1'), 'utf8'),
    ],
    {
      env: { ...process.env, FLOPPY_DATA: JSON.stringify({ action, ...options }) },
      stdio: ['ignore', 'pipe', 'pipe'],
      encoding: 'utf8',
    }
  ).trim()
}
try {
  const file = p.join(root, 'Résumé sample.bin')
  fs.writeFileSync(file, Buffer.alloc(65 * 1024, 17), { flag: 'wx' })
  assert(native.local(file))
  assert(!native.blocked(file))
  const disk = native.volume(file)
  assert(disk && disk === native.volume(root))
  assert(JSON.parse(inspect('volumes')).some((x) => native.volume(x.path) === disk && x.format === 'NTFS'))
  assert(files.info(file).allocationKnown)
  assert(files.info(file).allocated > 0)
  inspect('safeSource', { path: file })
  const handle = fs.openSync(file, 'r')
  try {
    assert.throws(() => inspect('safeSource', { path: file }))
    const owners = JSON.parse(inspect('lockOwners', { path: file }))
    assert(Array.isArray(owners) && owners.every((x) => typeof x.name === 'string' && !x.opened))
  } finally {
    fs.closeSync(handle)
  }
  fs.writeFileSync(file + ':Zone.Identifier', '[ZoneTransfer]\r\nZoneId=3\r\n')
  assert.throws(() => inspect('safeSource', { path: file }))
  fs.linkSync(file, p.join(root, 'Hardlink.bin'))
  assert.throws(() => files.reviewedFile(file))
  const result = files.scan(root)
  assert.equal(result.items.length, 1)
  assert(result.items[0].linked)
  assert.equal(result.total, files.info(file).allocated)
  const sensors = JSON.parse(inspect('health'))
  assert(Array.isArray(sensors.top) && Object.hasOwn(sensors, 'temperature'))
  const shortcut = p.join(root, 'Disposable.lnk')
  const parked = p.join(root, 'Parked.lnk')
  fs.writeFileSync(shortcut, 'synthetic data', { flag: 'wx' })
  if (inspect('ownedShortcut', { path: shortcut }) === 'True') {
    const command = { source: shortcut, target: parked, hash: files.digest(shortcut) }
    assert.throws(() => inspect('moveShortcut', { ...command, hash: 'changed' }))
    inspect('moveShortcut', command)
    assert.equal(files.digest(parked), command.hash)
    inspect('moveShortcut', { source: parked, target: shortcut, hash: command.hash })
    assert.equal(files.digest(shortcut), command.hash)
  } else {
    assert.throws(() =>
      inspect('moveShortcut', { source: shortcut, target: parked, hash: files.digest(shortcut) })
    )
  }
  console.log(
    'PASS portable Electron native allocation, volume ID, open-file and stream guards, hard-link accounting'
  )
} finally {
  fs.rmSync(root, { recursive: true, force: true })
}
