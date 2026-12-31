const test = require('node:test')
const assert = require('node:assert/strict')
const { rank, local, candidate } = require('../app/space-plan')
const file = {
  kind: 'Video',
  path: 'D:\\Renders\\Coast.mov',
  size: 2e9,
  allocated: 2e9,
  access: 0,
  modified: 0,
}
test('recommend only old, ordinary media and archives from this scan', () => {
  const rows = [
    { ...file, linked: true },
    { ...file, allocationKnown: false },
    { ...file, path: 'C:\\OneDrive - Example\\file.mp4' },
    { ...file, path: '\\\\server\\share\\data.mp4' },
    { ...file, path: 'D:\\Synced\\test.zip' },
    { ...file, path: 'D:\\Alias\\test.zip' },
    { ...file, kind: 'Installers' },
    { ...file, access: Date.now() },
    { ...file, modified: Date.now() },
    { ...file, size: 99e6 },
    { ...file, allocated: 0 },
  ]
  const locations = [{ type: 'Sync', path: 'd:\\synced' }],
    accounts = [{ path: 'd:\\alias' }]
  assert.equal(candidate(rows, locations, accounts), undefined)
  assert.ok(local(file, locations, accounts))
  assert.equal(candidate([...rows, file], locations, accounts), file)
})
test('rank by reported headroom, excluding stale, invalid, queued, alias and direct destinations', () => {
  const accounts = ['a', 'b', 'c', 'd', 'e', 'f'].map((id) => ({ id, name: id, owner: 'Personal' }))
  accounts.push({ id: 'local', path: 'D:\\Alias' }, { id: 's3', direct: true })
  const report = {
    space: {
      a: { free: 2.99e9 },
      b: { free: 5e9 },
      c: { free: 3e9 },
      d: { free: 8e9, stale: true },
      e: { free: 20, total: 2 },
    },
  }
  assert.ok(!rank(accounts, file.size, report).some((x) => x.fits))
  for (const q of Object.values(report.space)) q.checked = Date.now()
  assert.ok(!rank([{ id: 'b' }], file.size, report).some((x) => x.fits))
  const choices = rank(accounts, file.size, report)
  assert.equal(choices.length, 6)
  assert.deepEqual(
    choices.filter((x) => x.fits).map((x) => x.account.id),
    ['b', 'c']
  )
  assert.deepEqual(
    choices.slice(3).map((x) => x.free),
    [null, null, null]
  )
  for (const key of ['pending', 'uploading', 'retrying', 'unavailable'])
    assert.ok(!rank(accounts, file.size, { ...report, [key]: 1 }).some((x) => x.fits))
  assert.ok(!rank(accounts, 11e9, { space: { b: { free: 12e9 } } }).some((x) => x.fits))
  assert.ok(!rank(accounts, file.size, undefined).some((x) => x.fits))
})
