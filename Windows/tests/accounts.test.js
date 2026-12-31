const test = require('node:test'),
  assert = require('node:assert/strict'),
  fs = require('node:fs'),
  p = require('node:path'),
  os = require('node:os'),
  c = require('node:crypto')
function fixture(t) {
  const base = fs.mkdtempSync(p.join(fs.realpathSync(os.tmpdir()), 'floppy-roots-')),
    root = p.join(base, 'app')
  const db = require('../app/state')(root)
  t.after(() => {
    db.close()
    fs.rmSync(base, { recursive: true, force: true })
  })
  const accounts = ['a', 'b'].map((id, i) =>
    db.put('accounts', {
      id,
      name: id,
      provider: i ? 'Drime' : 'pCloud',
      grant: 'token' + id,
      subject: id.repeat(64),
    })
  )
  const brokers = new Map(),
    objects = new Map(),
    errors = []
  let unavailable
  const options = {
    db,
    root,
    notify: (event) => {
      if (event?.error) errors.push(event.error)
    },
    remote() {},
    run: async (args, o, input, binary) => {
      const q = JSON.parse(input)
      const id = args[1].slice(0, -1)
      assert.equal(q.Subject, id.repeat(64))
      const data = Buffer.from(id.repeat(12))
      return binary
        ? data.subarray(q.Offset, q.Offset + q.Length)
        : JSON.stringify({ size: data.length, version: c.hash('sha256', id) })
    },
    start(bin, r, create, read, closed, change) {
      if (r.account === unavailable) throw Error('Broker unavailable')
      if (create) fs.mkdirSync(p.join(root, 'Cloud-' + r.key.slice(0, 24)))
      const h = {
        read,
        closed,
        change,
        ready: Promise.resolve('root-' + r.account),
        stop: async () => {
          brokers.delete(r.account)
        },
        command: async (op, x) => {
          assert.equal(r.key, x.route)
          if (op === 'add') objects.set(x.id, r.key)
          assert.equal(objects.get(x.id), r.key)
          return { fileId: '6', clean: true, pinned: false, bytes: 0 }
        },
      }
      brokers.set(r.account, h)
      return h
    },
  }
  const manager = () => require('../app/native-roots')(options)
  const act = (m, i, op, args = {}) => m.action({ op, id: accounts[i].id, grant: accounts[i].grant, ...args })
  return { db, options, manager, act, brokers, accounts, errors, fail: (id) => (unavailable = id) }
}
test('W4 · independent accounts serve identical names, survive restart, and restore WinFsp only on the final disconnect', async (t) => {
  const { manager, act, brokers, accounts, db } = fixture(t)
  let m = manager()
  const a = await act(m, 0, 'enable', { resumeWinFsp: true, previews: true })
  const b = await act(m, 1, 'enable')
  assert.notEqual(a.folder, b.folder)
  assert.equal(b.previews, false)
  const [one, two] = await Promise.all([0, 1].map((i) => act(m, i, 'add', { path: 'same.txt' })))
  assert.notEqual(one.id, two.id)
  assert.equal(m.summaries().length, 2)
  assert.equal((await brokers.get('a').read(one.id, 0, 4)).toString(), 'aaaa')
  assert.equal((await brokers.get('b').read(two.id, 0, 4)).toString(), 'bbbb')
  await assert.rejects(brokers.get('a').read(two.id, 0, 4))
  await assert.rejects(act(m, 1, 'unpin', { file: one.id }))
  assert.equal(m.page(accounts[1]).files[0].id, two.id)
  assert.throws(() => m.page({ ...accounts[1], grant: accounts[0].grant }))
  await act(m, 0, 'writeback', { writeback: true })
  assert(!m.page(accounts[1]).writeback)
  db.put('accounts', { ...accounts[0], grant: 'new' })
  await assert.rejects(brokers.get('a').read(one.id, 0, 4))
  assert.throws(() => m.page(accounts[0]))
  db.put('accounts', accounts[0])
  await m.close()
  assert.equal(brokers.size, 0)
  m = manager()
  await m.track()
  assert.equal(brokers.size, 2)
  assert(m.page(accounts[0]).writeback)
  assert.equal(m.page(accounts[1]).folder, b.folder)
  assert.equal((await act(m, 0, 'rollback')).restoreWinFsp, false)
  assert(m.enabled('b'))
  assert(!m.enabled('a'))
  assert.equal((await brokers.get('b').read(two.id, 1, 2)).toString(), 'bb')
  assert.equal((await act(m, 1, 'rollback')).restoreWinFsp, true)
  assert(!m.enabled())
  assert.equal((await act(m, 0, 'enable')).folder, a.folder)
  assert.equal((await act(m, 0, 'rollback')).restoreWinFsp, false)
})
test('W4 · a failed native reconnect is isolated and a legacy single-root journal migrates in place', async (t) => {
  const { db, options, manager, act, brokers, accounts, errors, fail } = fixture(t)
  const old = require('../app/cloud-root')(options)
  const route = await act(old, 0, 'enable')
  const file = await act(old, 0, 'add', { path: 'one.txt' })
  await old.close()
  const m = manager()
  assert(!db.get('nativeRoute', 'current'))
  assert.equal(m.page(accounts[0]).folder, route.folder)
  assert.equal(m.page(accounts[0]).files[0].id, file.id)
  fail('a')
  await act(m, 1, 'enable')
  await m.track()
  await m.track()
  assert.equal(errors.length, 1)
  assert(m.summaries().find((x) => x.account === 'a').retryAt)
  assert(brokers.has('b'))
  fail(null)
  await act(m, 0, 'refresh')
  assert(brokers.has('a'))
  assert(!m.summaries().find((x) => x.account === 'a').retryAt)
  await m.close()
})

test('W3/W4 · a verified placement shortcut must match the original root, grant, path, receipt and digest', async (t) => {
  const { options, manager, act, accounts, db } = fixture(t)
  let checks = 0
  options.recheck = async () => {
    checks++
  }
  const m = manager()
  const r = await act(m, 0, 'enable')
  await act(m, 1, 'enable')
  const hash = c.hash('sha256', 'a'.repeat(12)),
    remote = 'Floppy Archive/test/book.txt'
  const a = accounts[0]
  const receipt = db.put('activity', {
    id: 'uploaded',
    type: 'Verified upload',
    subject: a.subject,
    account: a.id,
    grant: a.grant,
    hash,
    version: '1',
    size: 12,
    remote,
  })
  await assert.rejects(act(m, 1, 'migrate', { receipt: receipt.id }))
  const mapped = await act(m, 0, 'migrate', { receipt: receipt.id })
  assert.equal(checks, 1)
  const j = {
    account: a.id,
    grant: a.grant,
    upload: receipt.id,
    nativeFile: mapped.id,
    rootKey: mapped.route,
    hash,
    remote,
    cloudTarget: p.join(r.folder, mapped.name),
  }
  await m.verifyShortcut(j)
  const moved = db.put('activity', { ...j, id: 'move', type: 'Recycle', size: 12, version: receipt.version })
  const routes = require('../app/routes')({ db, drive: { nativeRoot: m, recheck: options.recheck } })
  assert.equal(await routes.reopen(moved, () => false), j.cloudTarget)
  assert.equal(checks, 2)
  assert(db.get('activity', moved.id).reopened)
  await assert.rejects(routes.reopen(moved, () => true))
  db.put('activity', { ...moved, undone: true })
  await assert.rejects(routes.reopen(moved, () => false))
  for (const bad of [
    { hash: 'bad' },
    { rootKey: 'wrong' },
    { remote: 'different' },
    { grant: 'wrong' },
    { account: 'b', grant: accounts[1].grant },
    { cloudTarget: p.join(r.folder, 'other') },
  ])
    await assert.rejects(m.verifyShortcut({ ...j, ...bad }))
  await act(m, 0, 'rollback')
  await assert.rejects(m.verifyShortcut(j))
  await m.close()
})

for (const provider of ['pCloud', 'Drime'])
  test(
    'W2/W3 · ' + provider + ' enrollment, renewal, upgrade, transfer and recovery-only guards',
    async (t) => {
      const {
        db,
        options: { root },
      } = fixture(t)
      for (const { id } of db.list('accounts')) db.drop('accounts', id)
      const { PassThrough } = require('node:stream'),
        { EventEmitter } = require('node:events')
      const secret = 'synthetic-personal-token'
      const config = p.join(root, 'connections.conf')
      let subject = 'c'.repeat(64),
        generation = 0,
        bytes,
        account
      const spawnHelper = (_, args, { env }) => {
        const proc = Object.assign(new EventEmitter(), {
          stdin: new PassThrough(),
          stdout: new PassThrough(),
          stderr: new PassThrough(),
        })
        const [cmd, target, name, source] = args.slice(args.indexOf('--retries') + 2)
        assert(!args.join(' ').includes(secret))
        if (args[1] === config) assert.equal(env.FLOPPY_SCOPE, account.id)
        else assert.equal(env.FLOPPY_SCOPE, undefined)
        setImmediate(() => {
          let result = ''
          switch (cmd) {
            case 'config':
              if (target === 'create') {
                assert.equal(source, provider.toLowerCase())
                const fields = JSON.parse(env.FLOPPY_OPTIONS)
                if (provider === 'Drime') assert.equal(fields[fields.indexOf('access_token') + 1], secret)
                else assert(fields.includes('config_auth_no_browser'))
                fs.writeFileSync(args[1], 'RCLONE_ENCRYPT_V0:' + ++generation)
              }
              break
            case 'floppy-identity':
              result = subject
              break
            case 'floppy-owner':
              result = 'Unknown'
              break
            case 'floppy-page':
              result = '{"Rows":[]}'
              break
            case 'about':
              result = '{"free":34567,"total":45678}'
              break
            case 'floppy-upload':
              assert(env.FLOPPY_UPLOAD_BINDING.endsWith([account.id, subject, name].join('|')))
              bytes = fs.readFileSync(source)
              assert.equal(env.FLOPPY_UPLOAD_DIGEST, c.hash('sha256', bytes))
              break
            case 'lsjson':
              result = JSON.stringify({ ID: 'one', Size: bytes.length, ModTime: 'now' })
              break
            case 'cat':
              result = bytes
              break
            default:
              assert.fail(cmd)
          }
          proc.stdout.write(result)
          proc.emit('close', 0)
        })
        return proc
      }
      const drive = require('../app/cloud').drive({
        root,
        db,
        spawnHelper,
        safeStorage: {
          isEncryptionAvailable: () => true,
          encryptString: (x) => Buffer.from(x),
          decryptString: (x) => x.toString(),
        },
      })
      const credentials = {
        provider,
        name: 'Test ' + provider,
        ...(provider === 'Drime' ? { password: secret } : {}),
      }
      if (provider === 'Drime') {
        await assert.rejects(drive.add({ ...credentials, workspace: '-10' }), /workspace ID/)
        await assert.rejects(drive.add({ ...credentials, clientId: 'public' }), /Choose a public/)
      }
      await drive.add(credentials)
      account = db.list('accounts')[0]
      assert.equal(account.subject, subject)
      assert.equal(account.direct, false)
      assert.equal(account.owner, 'Unassigned')
      assert(!JSON.stringify(account).includes(secret))
      const saved = fs.readFileSync(config)
      await assert.rejects(drive.add({ ...credentials, name: 'Same cloud' }), /already connected/)
      subject = 'd'.repeat(64)
      await assert.rejects(drive.add({ ...credentials, renew: account.id }), /identity differs/)
      assert.deepEqual(fs.readFileSync(config), saved)
      subject = account.subject
      await drive.add({ ...credentials, renew: account.id })
      assert.equal(db.get('accounts', account.id).grant, account.grant)
      db.put('accounts', { ...account, direct: true, subject: null })
      const upgraded = await drive.upgradeProvider(account)
      assert.equal(upgraded.direct, false)
      assert.equal(upgraded.subject, subject)
      assert.equal(upgraded.grant, account.grant)
      assert.equal((await drive.capacity()).space[account.id].free, 34567)
      const path = p.join(root, 'fixture.txt')
      fs.writeFileSync(path, 'fixture bytes')
      const upload = await drive.upload({ id: account.id, path })
      assert.match(upload, /^Floppy Archive\//)
      assert.equal(db.list('activity').find((x) => x.remote === upload).subject, subject)
      drive.recoveryMode({ ...account, enabled: true })
      assert.throws(() => drive.upload({ id: account.id, path }), /recovery-only/)
      assert.deepEqual((await drive.capacity()).space, {})
    }
  )

test('W4 · a busy account defers its own reconnect while another account gets service', async (t) => {
  const { manager, act, brokers } = fixture(t)
  let m = manager()
  await act(m, 0, 'enable')
  await act(m, 1, 'enable')
  await m.close()
  m = manager()
  await m.track((id) => id === 'a')
  assert(!brokers.has('a'))
  assert(brokers.has('b'))
  await m.track()
  assert(brokers.has('a'))
  await m.close()
})

test('W1/W3 · managed pCloud and Drime directories stay out of local move suggestions', () => {
  const { local } = require('../app/space-plan')
  for (const name of ['pCloud Drive', 'pCloud Sync', 'Drime', 'Drime Sync'])
    assert(!local({ path: 'D:/' + name + '/movie.mp4' }, [], []))
  assert(local({ path: 'D:/Examples/Drime Samples/movie.mp4' }, [], []))
})

test('W3/W4 · only complete, measured native downloads on this disk can be reviewed and released under their original account', async (t) => {
  const { manager, act, accounts, options, db, brokers } = fixture(t)
  options.allocation = () => 4096
  const m = manager()
  await act(m, 0, 'enable')
  await act(m, 1, 'enable')
  const a = await act(m, 0, 'add', { path: 'one.txt' })
  const b = await act(m, 1, 'add', { path: 'one.txt' })
  const volume = db.get('nativeRoute', 'a').volume
  const cached = { ...a, bytes: a.size }
  db.put('nativeFiles', cached)
  db.put('nativeFiles', { ...b, bytes: b.size, pinned: true })
  assert.deepEqual(m.downloads('wrong-disk'), [])
  const entries = m.downloads(volume)
  assert.equal(entries.length, 1)
  assert.equal(entries[0].allocated, 4096)
  assert.equal(entries[0].file, a.id)
  await assert.rejects(m.release({ ...accounts[1], entries }))
  for (const changes of [
    { missing: true },
    { clean: false },
    { bytes: 1 },
    { pinned: true },
    { pendingAlias: 'some' },
    { creating: true },
  ]) {
    db.put('nativeFiles', { ...cached, ...changes })
    assert.deepEqual(m.downloads(volume), [])
    await assert.rejects(m.release({ ...accounts[0], entries }))
  }
  db.put('nativeFiles', cached)
  const broker = brokers.get('a'),
    old = broker.command
  let removed = 0
  broker.command = async (op, file) => {
    const result = await old(op, file)
    if (op === 'release') removed++
    else result.bytes = file.size
    return result
  }
  await assert.rejects(m.release({ ...accounts[0], entries: [{ ...entries[0], version: 'other' }] }))
  assert.equal(removed, 0)
  await m.release({ ...accounts[0], entries })
  assert.equal(removed, 1)
  assert.equal(m.downloads(volume).length, 0)
  assert.equal(db.list('activity')[0].type, 'Cloud Files cache release')
  assert(db.get('nativeFiles', b.id).pinned)
  await m.close()
})

test('W4 · returning from a downgrade merges a matching journal and refuses mismatched root identities', async (t) => {
  const { manager, act, db } = fixture(t)
  const m = manager()
  await act(m, 0, 'enable')
  await m.close()
  const route = db.get('nativeRoute', 'a')
  db.put('nativeRoute', { ...route, id: 'current', rootID: 'different' })
  assert.throws(manager, /Conflicting native/)
  assert.equal(db.get('nativeRoute', 'a').rootID, route.rootID)
  assert.equal(db.get('nativeRoute', 'current').rootID, 'different')
  db.put('nativeRoute', { ...route, id: 'current', enabled: false })
  const back = manager()
  assert(!back.enabled())
  assert(!db.get('nativeRoute', 'current'))
  await back.close()
})
