// Explicit Windows field exercise. Use a fresh disposable account. Never
// connect to the normal Floppy profile or remove any remote object.
const assert = require('node:assert/strict')
const { _electron } = require('playwright-core')
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  crypto = require('node:crypto')
const { createInterface } = require('node:readline/promises')
const [folder, expected, consent] = process.argv.slice(2)
const oneDrive = { 'OneDrive Personal': 'Personal', 'OneDrive Business': 'Work' }
assert.equal(process.platform, 'win32')
assert.equal(consent, '--disposable-account')
assert(
  [
    'Google Drive',
    'Dropbox',
    'Box',
    'WebDAV',
    'Nextcloud',
    'pCloud',
    'Drime',
    'Local folder',
    ...Object.keys(oneDrive),
  ].includes(expected)
)
const provider = Object.hasOwn(oneDrive, expected) ? 'OneDrive' : expected
const exe = p.resolve(folder, 'Floppy.exe')
assert(fs.statSync(exe).isFile())
const base = fs.mkdtempSync(p.join(os.tmpdir(), 'floppy-provider-')),
  local = p.join(base, 'Local'),
  root = p.join(local, 'Floppy')
const input = p.join(base, 'Input'),
  out = p.join(base, 'Restored')
for (const dir of [input, out]) fs.mkdirSync(dir)
const source = p.join(input, crypto.randomUUID() + '.txt')
fs.writeFileSync(source, crypto.randomBytes(9 * 1024 * 1024 + 123), { flag: 'wx' })
const digest = (file) => crypto.hash('sha256', fs.readFileSync(file))
const original = digest(source)
const db = require('../app/state')(root)
db.put('settings', { id: 'user', last: input, scan: true, tray: false, measure: false })
db.close()
let app, page
const call = (action, args = {}) =>
  page.evaluate(({ action, args }) => window.floppy.call(action, args), { action, args })
const cloud = (method, args) => call('cloud', { method, ...args })
async function launch() {
  const env = { ...process.env, LOCALAPPDATA: local, APPDATA: p.join(base, 'Roaming') }
  delete env.ELECTRON_RUN_AS_NODE
  app = await _electron.launch({
    executablePath: exe,
    args: ['--user-data-dir=' + p.join(base, 'Profile')],
    env,
  })
  page = await app.firstWindow()
  await page.locator('aside nav').waitFor({ state: 'attached' })
  assert.equal((await call('state')).settings.last, input, 'Refusing to use an existing profile')
}
async function run() {
  console.log('Isolated fixture retained at', base)
  await launch()
  assert.equal((await call('state')).accounts.length, 0)
  if (provider === 'Local folder') {
    const path = p.join(base, 'Alias')
    fs.mkdirSync(path)
    await cloud('add', { provider, name: 'Test', path })
  } else {
    const prompt = createInterface({ input: process.stdin, output: process.stdout })
    try {
      const response = await prompt.question(
        'Connect one disposable ' +
          expected +
          ' account in Cloud Drive. Leave it unmounted. Type UPLOAD to create and retain one 9 MiB test file and perform repeated reads. '
      )
      assert.equal(response, 'UPLOAD')
    } finally {
      prompt.close()
    }
  }
  const state = await call('state')
  assert.equal(state.accounts.length, 1)
  const [a] = state.accounts
  assert.equal(a.provider, provider)
  if (['pCloud', 'Drime'].includes(provider)) {
    assert(!a.direct)
    assert.match(a.subject, /^[a-f0-9]{64}$/)
    const quota = await cloud('capacity', { id: a.id })
    assert(Number.isSafeInteger(quota.space[a.id].free))
    assert(Array.isArray((await cloud('page', { id: a.id })).rows))
  }
  if (oneDrive[expected]) assert.equal(a.detected, oneDrive[expected])
  assert(!(await cloud('status')).letter)
  const id = a.id
  const remote = await cloud('upload', { id, path: source })
  const receipt = (await call('state')).activity.find((x) => x.source === source && x.remote === remote)
  assert.equal(receipt.hash, original)
  console.log('Retained generated remote object', remote)
  await cloud('recheck', { id: receipt.id })
  await call('settings', { speed: 2 })
  await page.evaluate(() => {
    let stopped = false
    window.floppy.on((m) => {
      if (!stopped && m.progress?.label === 'Downloading' && m.progress.done > 0) {
        stopped = true
        window.floppy.call('cancel')
      }
    })
  })
  await assert.rejects(cloud('download', { id, path: remote, folder: out, receipt: receipt.id }))
  const [job] = (await call('state')).transfers
  assert.equal(job.offset, 8 * 1024 * 1024)
  assert(!fs.existsSync(job.target))
  await app.close()
  await launch()
  const target = await cloud('resume', { id: job.id })
  assert.equal(digest(target), original)
  assert.equal(digest(source), original)
  assert.equal((await call('state')).transfers.length, 0)
  console.log('PASS', expected, 'upload, recheck, 8 MiB checkpoint, cold resume and restored hash', original)
}
run()
  .catch((e) => {
    console.error(e)
    process.exitCode = 1
  })
  .finally(async () => {
    if (app) await app.close()
  })
