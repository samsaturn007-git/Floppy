// R1 instrumentation. Only touches an automatically generated tree.
const { scan } = require('../app/files')
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  assert = require('node:assert/strict')
const root = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-scale-'))
const first = [],
  stop = new Error('First batch received')
try {
  for (let i = 0; i < 100; i++) {
    const dir = p.join(root, 'g' + i)
    fs.mkdirSync(dir)
    for (let j = 0; j < 1000; j++) fs.writeFileSync(p.join(dir, 'file-' + j + '.txt'), 'fixture')
  }
  const excluded = p.join(root, 'exclude')
  fs.mkdirSync(excluded)
  fs.writeFileSync(p.join(excluded, 'hidden'), 'hidden')
  let full
  for (let n = 0; n < 20; n++) {
    const start = performance.now()
    try {
      const result = scan(root, {
        exclude: [excluded],
        first: (items) => {
          assert.equal(items.length, 32)
          first.push(performance.now() - start)
          if (n > 0) throw stop
        },
      })
      assert.equal(result.items.length, 100000)
      assert.ok(result.skipped >= 1)
      full = performance.now() - start
    } catch (e) {
      if (e !== stop) throw e
    }
  }
  assert.equal(first.length, 20)
  console.log(
    JSON.stringify({
      host: os.type(),
      arch: os.arch(),
      trials: first.length,
      p95ms: first.sort((a, b) => a - b)[18],
      fullms: full,
    })
  )
} finally {
  fs.rmSync(root, { recursive: true, force: true })
}
