// Exercise real SQLite/WAL recovery by cutting the worker at durable boundaries.
// The fixture models a provider allowing only exclusive create and full readback.
const fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  assert = require('node:assert/strict')
const { spawnSync } = require('node:child_process')
const state = require('../app/state'),
  { digest } = require('../app/files')
const cuts = ['Preparing', 'Uploading', 'committed', 'Checking', 'readback', 'receipt']
function fixture(folder, cut) {
  const root = p.join(folder, 'profile'),
    source = p.join(folder, 'original.dat')
  const db = state(root)
  const put = db.put.bind(db)
  db.put = (kind, x) => {
    const value = put(kind, x)
    if ((kind === 'uploads' && cut === x.phase) || (kind === 'activity' && cut === 'receipt'))
      process.exit(74)
    return value
  }
  const queue = require('../app/uploads')({
    db,
    root,
    remote: (id, name) => p.join(folder, name),
    notify: () => {},
    async run(args, opts, stdin, stream) {
      if (args[0] === 'floppy-identity') return '1'.repeat(64)
      if (args[0] === 'floppy-upload') {
        const name = p.join(folder, args[2])
        if (!fs.existsSync(name)) {
          fs.mkdirSync(p.dirname(name), { recursive: true })
          fs.copyFileSync(args[3], name, fs.constants.COPYFILE_EXCL)
        } else assert.equal(digest(name), digest(args[3]))
        if (cut === 'committed') process.exit(74)
      } else if (args[0] === 'copyto') {
        fs.copyFileSync(args[1], args[2], fs.constants.COPYFILE_EXCL)
        if (cut === 'committed') process.exit(74)
      } else if (args[0] === 'lsjson') return JSON.stringify({ ID: 'one', Size: fs.statSync(args[1]).size })
      else if (args[0] === 'cat') {
        stream(fs.readFileSync(args[1]))
        if (cut === 'readback') process.exit(74)
      } else throw Error('Unexpected command')
    },
  })
  return { queue, source, db }
}
async function run() {
  if (process.argv[2] === 'child') {
    const { db, queue, source } = fixture(process.argv[3], process.argv[4])
    db.put('accounts', {
      id: 'one',
      provider: process.argv[6] || (process.argv[5] === 'session' ? 'Google Drive' : 'Local folder'),
      grant: 'original',
    })
    await queue.upload({ id: 'one', path: source })
    throw Error('Missed checkpoint')
  }
  const rounds = Number(process.argv[2] || 1)
  const root = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-cuts-'))
  try {
    for (const backend of process.argv[3] ? [process.argv[3]] : ['exclusive', 'session'])
      for (const cut of cuts) {
        for (let i = 0; i < rounds; i++) {
          const dir = fs.mkdtempSync(p.join(root, 'case-'))
          const file = p.join(dir, 'original.dat')
          fs.writeFileSync(file, 'Receipt and restart ' + i)
          const hash = digest(file)
          const proc = spawnSync(
            process.execPath,
            [__filename, 'child', dir, cut, backend, process.argv[4] || ''],
            {
              timeout: 15000,
            }
          )
          assert.equal(proc.status, 74, proc.stderr.toString())
          const { db, queue } = fixture(dir)
          try {
            const [job] = db.list('uploads')
            assert.ok(job)
            assert.equal(job.session, backend === 'session')
            if (backend === 'exclusive' && cut === 'Uploading') {
              // Direct adapters cannot assume a missing object means no commit.
              await assert.rejects(queue.resumeUpload(job))
              assert.equal(db.get('uploads', job.id).phase, 'Action needed')
              assert.equal(fs.existsSync(p.join(dir, job.path)), false)
            } else {
              await queue.resumeUpload(job)
              assert.equal(db.list('uploads').length, 0)
              const [receipt] = db.list('activity')
              assert.equal(receipt.hash, hash)
              assert.equal(receipt.remote, job.path)
              assert.equal(digest(p.join(dir, receipt.remote)), hash)
              assert.equal(fs.readdirSync(dir).length, 3)
              if (backend === 'session') assert.equal(fs.readdirSync(p.join(dir, 'Floppy Archive')).length, 1)
            }
            assert.equal(digest(file), hash)
          } finally {
            db.close()
          }
          fs.rmSync(dir, { recursive: true })
        }
        console.log('PASS', process.argv[4] || backend, cut, rounds)
      }
  } finally {
    fs.rmSync(root, { recursive: true, force: true })
  }
}
run().catch((e) => {
  console.error(e)
  process.exitCode = 1
})
