// Each broker owns one explicitly registered tree. All remote writes create verified versions.
const fs = require('node:fs'),
  p = require('node:path'),
  c = require('node:crypto')
const { spawn } = require('node:child_process')
const { check, safe, uid, free, ordinary } = require('./files')
const { relative, supported, trees } = require('./native-tree')
const { volume } = require('./native')
const hash = (value) => c.hash('sha256', JSON.stringify(value))
function host(bin, route, create, fetch, ended, changed) {
  const child = spawn(bin, [route.key, create ? 'create' : 'open', route.previews ? 'previews' : 'limited'], {
    windowsHide: true,
    env: { SystemRoot: process.env.SystemRoot, LOCALAPPDATA: process.env.LOCALAPPDATA },
  })
  child.stderr.resume()
  let pending,
    closed = false
  const write = (line) => {
    if (!closed) child.stdin.write(line + '\n')
  }
  const fail = () => {
    if (closed) return
    closed = true
    pending?.reject(Error('Cloud Files stopped. Keep local files and reconnect.'))
    ended()
  }
  child.once('error', fail)
  child.once('close', fail)
  child.stdin.on('error', fail)
  function request(line, timeout = 60000) {
    check(!closed && !pending, 'Finish the current Cloud Files action.')
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        child.kill()
        fail()
      }, timeout)
      pending = {
        resolve: (v) => {
          clearTimeout(timer)
          pending = null
          resolve(v)
        },
        reject: (e) => {
          clearTimeout(timer)
          pending = null
          reject(e)
        },
      }
      if (line) write(line)
    })
  }
  const ready = request(null, 15000)
  require('node:readline')
    .createInterface({ input: child.stdout })
    .on('line', (line) => {
      const [op, a, b, d, e] = line.split(' ')
      if (op === 'change') {
        changed(a, b === '1')
        return
      }
      if (op === 'fetch') {
        if (!/^\d+$/.test(a)) return
        fetch(b, Number(d), Number(e)).then(
          (buf) => write('data ' + a + ' ' + buf.toString('hex')),
          () => write('data ' + a + ' -')
        )
      } else if (op === 'ready') pending?.resolve(a)
      else if (op === 'ok')
        pending?.resolve({ clean: a === '1', pinned: b === '1', bytes: Number(d), fileId: e })
      else
        pending?.reject(
          Error('Windows rejected the Cloud Files operation. Check NTFS, identity, edits and pins.')
        )
    })
  return {
    ready,
    command: (action, x, ...extra) =>
      request(
        [action, x.id, Buffer.from(relative(x.name)).toString('hex'), x.size, x.fileId || '0', ...extra].join(
          ' '
        ),
        ['pin', 'snapshot', 'commit', 'verify'].includes(action) ? 3600000 : 60000
      ),
    stop: async () => {
      if (closed) return
      const done = new Promise((resolve) => child.once('close', resolve))
      write('stop')
      const timer = setTimeout(() => child.kill(), 5000)
      await done
      clearTimeout(timer)
    },
  }
}
function cloudRoot({
  db,
  root,
  bin,
  run,
  remote,
  notify,
  recheck,
  upload,
  resume,
  checkNetwork = async () => {},
  start = host,
  routeId = 'current',
  cacheAllowance,
}) {
  const changed = new Set()
  const { rangeCache, usage, eviction } = require('./native-cache')
  const cache = rangeCache()
  let nextEviction = 0
  let generation = 0,
    live,
    working = false,
    reads = Promise.resolve(),
    waiting = 0
  const current = () => db.get('nativeRoute', routeId)
  const entries = (r) => [...db.native(r.key).files.values()]
  const checks = new Set()
  async function checkFiles(r) {
    const until = Date.now() + 500
    let limit = 75
    for (const id of checks) {
      if (!limit-- || Date.now() >= until) break
      checks.delete(id)
      const x = db.get('nativeFiles', id)
      if (!x || x.pendingAlias || x.route !== r.key) continue
      try {
        await inspect(x)
      } catch (err) {
        if (!live) throw err
        db.put('nativeFiles', { ...x, missing: true, clean: false, pinVerified: null })
      }
    }
  }
  function refreshFiles(r) {
    checks.clear()
    for (const id of db.native(r.key).files.keys()) checks.add(id)
    return checkFiles(r)
  }
  const folder = (r) => p.join(root, 'Cloud-' + r.key.slice(0, 24))
  function account(r) {
    const a = db.get('accounts', r.account)
    check(
      a?.subject && a.grant === r.grant && a.subject === r.subject && !a.recoveryOnly && !a.direct,
      'Reconnect the original account.'
    )
    check(volume(root) === r.volume, 'Original sync root volume unavailable.')
    return a
  }
  async function range(r, x, offset = 0, length = 0, verify = false) {
    await checkNetwork()
    const a = account(r)
    remote(a.id, x.path)
    const result = await run(
      ['floppy-range', a.id + ':', '--retries', '1', '--low-level-retries', '1'],
      [],
      JSON.stringify({
        Path: x.path,
        Subject: r.subject,
        Version: x.version,
        Offset: offset,
        Length: length,
        Digest: verify,
      }),
      !!length
    )
    account(r)
    if (length) {
      check(result.length === length, 'Incomplete range.')
      return result
    }
    const meta = JSON.parse(result)
    check(
      /^[a-f0-9]{64}$/.test(meta.version) && Number.isSafeInteger(meta.size) && meta.size > 0,
      'File has no stable revision.'
    )
    if (verify)
      check(
        meta.version === x.version &&
          meta.size === x.size &&
          /^[0-9a-f]{64}$/.test(meta.digest) &&
          (!x.hash || meta.digest === x.hash),
        'Remote pin verification failed. Keep the local copy.'
      )
    return meta
  }
  function fetch(r, id, offset, length) {
    if (waiting >= 16) return Promise.reject(Error('Too many concurrent reads.'))
    waiting++
    const deadline = Date.now() + 40000
    const next = reads
      .then(async () => {
        const x = db.get('nativeFiles', id)
        check(
          Date.now() < deadline &&
            current()?.enabled &&
            current().key === r.key &&
            x?.route === r.key &&
            Number.isSafeInteger(offset) &&
            offset >= 0 &&
            Number.isSafeInteger(length) &&
            length > 0 &&
            length <= 1048576 &&
            offset <= x.size - length
        )
        account(r)
        const hit = cache.get(r, x, offset, length)
        if (hit) return hit
        try {
          const data = await range(r, x, offset, length)
          check(
            current()?.enabled && current().key === r.key && db.get('nativeFiles', id)?.version === x.version,
            'Version changed.'
          )
          cache.put(r, x, offset, data)
          return data
        } catch (e) {
          cache.clear()
          throw e
        }
      })
      .finally(() => waiting--)
    reads = next.catch(() => {})
    return next
  }
  async function close() {
    const old = live
    if (old) {
      await old.stop()
      if (old === live) live = null
    }
    await reads
    checks.clear()
    changed.clear()
    cache.clear()
  }
  async function open(r, create = false) {
    account(r)
    if (live) return
    const h = start(
      bin,
      r,
      create,
      (...args) => fetch(r, ...args),
      () => {
        if (live === h) {
          live = null
          cache.clear()
        }
      },
      (id, deleted) => {
        const x = db.get('nativeFiles', id)
        if (x?.route !== r.key || live !== h) return
        if (deleted) db.put('nativeFiles', { ...x, missing: true, clean: false, pinVerified: null })
        else changed.add(id)
      }
    )
    live = h
    try {
      const rootID = await h.ready
      check(rootID && (!r.rootID || r.rootID === rootID), 'Root identity changed.')
      r.rootID = rootID
      db.put('nativeRoute', r)
    } catch (e) {
      await close()
      throw e
    }
  }
  async function inspect(x, action = 'state') {
    const result = await live.command(action, x)
    check(!x.fileId || x.fileId === result.fileId, 'Placeholder was replaced.')
    const pinVerified = result.clean && result.pinned && result.bytes >= x.size ? x.pinVerified : null
    return db.put('nativeFiles', { ...x, ...result, pinVerified, seen: Date.now(), missing: false })
  }
  const tree = trees({ db, run, range, inspect, account, network: checkNetwork, notify })
  const edit = require('./native-edits').edits({
    root,
    db,
    command: (...args) => live.command(...args),
    account,
    range,
    recheck,
    upload,
    resume,
    network: checkNetwork,
    notify,
  })
  function status(offset = 0, paths = []) {
    const r = current()
    if (!r) return null
    const index = db.native(r.key),
      edits = edit.linked(r)
    return {
      ...index.page(offset, paths),
      checking: checks.size,
      resumeWinFsp: r.resumeWinFsp,
      account: r.account,
      enabled: r.enabled,
      connected: !!live,
      folder: folder(r),
      previews: r.previews,
      writeback: !!r.writeback,
      manageCache: !!r.manageCache,
      usage: { ...index.totals, staged: usage([], edits).staged },
      trees: tree.list(r),
      edits,
    }
  }
  async function track() {
    if (!live || working || !current()?.enabled || waiting) return
    const stamp = generation
    working = true
    try {
      const r = current()
      const pending = edit.linked(r)
      const ready = pending.find(
        (j) => !j.error || (db.get('activity', j.job) && !j.next && Date.now() - (j.attempted || 0) > 60000)
      )
      if (ready && ready.digest && !db.get('uploads', ready.job)) {
        const x = db.get('nativeFiles', ready.id)
        if (x && (ready.next || db.get('activity', ready.job) || (r.writeback && ready.phase === 'Staged'))) {
          await edit.send(r, x)
          return
        }
      }
      for (const id of [...changed].slice(0, 20)) {
        changed.delete(id)
        const x = db.get('nativeFiles', id)
        if (!x || r?.key !== x.route || x.pendingAlias) continue
        try {
          await inspect({ ...x, lastRead: Date.now(), exported: null })
        } catch {
          db.put('nativeFiles', { ...x, missing: true, clean: false })
        }
      }
      if (stamp !== generation) return
      if (checks.size) {
        await checkFiles(r)
        if (!checks.size) notify()
      }
      if (r.writeback && pending.length < 8) {
        const index = db.native(r.key)
        const id = [...index.dirty].find((id) => !checks.has(id) && !pending.some((j) => j.id === id))
        const candidate = id && db.get('nativeFiles', id)
        if (candidate) {
          await edit.send(r, candidate)
          return
        }
      }
      if (r.manageCache && Date.now() >= nextEviction) {
        nextEviction = Date.now() + 30000
        const candidate = eviction(
          entries(r),
          cacheAllowance ? cacheAllowance() : (db.get('settings', 'user')?.cache || 8) * 2 ** 30
        )
        if (candidate) {
          try {
            const before = await inspect(candidate)
            check(before.clean && !before.pinned && before.bytes >= before.size)
            const revision = await range(r, before)
            check(
              stamp === generation &&
                revision.version === before.version &&
                revision.size === before.size &&
                !changed.has(before.id)
            )
            await inspect(before, 'release')
            db.put('activity', {
              id: uid(),
              type: 'Cloud Files cache release',
              time: Date.now(),
              account: r.account,
              source: before.name,
              size: before.bytes,
            })
            notify()
          } catch {
            const latest = db.get('nativeFiles', candidate.id)
            if (latest) db.put('nativeFiles', { ...latest, retryEviction: Date.now() + 900000 })
          }
        }
      }
      await tree.step(r, () => generation !== stamp)
    } finally {
      working = false
    }
  }
  async function action({
    op,
    id,
    path,
    file,
    grant,
    destination,
    receipt,
    previews = false,
    writeback = false,
    manageCache,
    resumeWinFsp,
    treeID,
  }) {
    check(!working, 'Another Cloud Files action is running.')
    working = true
    try {
      let r = current()
      if (op === 'enable') {
        check(!writeback, 'Confirm automatic saves after connecting.')
        const a = db.get('accounts', id)
        check(
          a?.subject && a.grant === grant && !a.recoveryOnly && !a.direct && !r?.enabled,
          'Choose a verified cloud connection.'
        )
        check(
          !['transfers', 'uploads', 'intents'].some((k) =>
            db.list(k).some((x) => !x.account || x.account === id)
          ) && !db.list('activity').some((x) => x.pending && (!x.account || x.account === id)),
          'Finish interrupted work before switching drives.'
        )
        const prior = db.get('nativeHistory', id)
        const route =
          prior && prior.grant === grant
            ? prior
            : {
                key: hash([uid(), id, grant, a.subject]),
                account: id,
                subject: a.subject,
                grant,
                volume: volume(root),
              }
        r = {
          ...route,
          id: routeId,
          enabled: true,
          writeback: writeback === true,
          manageCache: false,
          resumeWinFsp: !!resumeWinFsp,
          previews: previews === true,
          letter: db.get('settings', 'user')?.letter || 'F',
          links: db
            .list('activity')
            .filter((x) => x.shortcut && !x.nativeFile && !x.undone)
            .map((x) => ({ id: x.id, link: x.shortcut, target: x.cloudTarget })),
        }
        check(r.volume, 'Volume identity unavailable.')
        db.put('nativeRoute', r)
        try {
          check(
            !r.rootID || fs.existsSync(folder(r)),
            'Original Cloud Files folder missing. Reconnect the original disk.'
          )
          await open(r, !fs.existsSync(folder(r)))
          await refreshFiles(r)
          db.put('nativeHistory', { ...r, id })
        } catch (e) {
          await close()
          db.put('nativeRoute', { ...r, enabled: false })
          throw e
        }
        return status()
      }
      check(r?.enabled && r.account === id && r.grant === grant, 'Review the current route again.')
      if (op === 'rollback') {
        check(
          !edit.linked(r).length,
          'Finish the queued Cloud Files version or keep the stage separately before switching.'
        )
        check(
          !r.writeback || (!changed.size && !checks.size && !db.native(r.key).dirty.size),
          'Finish automatic saves or stop automatic saves and export local changes before switching.'
        )
        await close()
        db.atomic(() => {
          db.put('nativeHistory', { ...r, id })
          db.put('nativeRoute', { ...r, enabled: false })
        })
        return status()
      }
      account(r)
      await open(r)
      if (op === 'link') {
        tree.begin(r, path)
        return status()
      }
      if (['pauseTree', 'scan', 'unlink'].includes(op)) {
        tree.control(r, treeID, op)
        return status()
      }
      if (op === 'skipTree') {
        tree.skip(r, treeID)
        return status()
      }
      if (op === 'manageCache') {
        check(typeof manageCache === 'boolean')
        db.put('nativeRoute', { ...r, manageCache })
        return status()
      }
      if (op === 'writeback') {
        db.put('nativeRoute', { ...r, writeback: writeback === true })
        return status()
      }
      if (op === 'refresh') {
        await refreshFiles(r)
        return status()
      }
      if (op === 'add' || op === 'migrate') {
        let verified
        if (op === 'migrate') {
          verified = db.get('activity', receipt)
          check(
            verified?.type === 'Verified upload' &&
              verified.account === r.account &&
              verified.grant === r.grant &&
              verified.subject === r.subject &&
              /^[a-f0-9]{64}$/.test(verified.hash) &&
              verified.version &&
              verified.remote,
            'The upload is not bound to this connection.'
          )
          path = verified.remote
        }
        const name = safe(p.posix.basename(path))
        check(supported(name), 'Choose a supported document, image or media file.')
        const meta = await range(r, { path })
        const key = hash([r.key, path, meta.version])
        const collision = db.native(r.key).names.get(require('./native-index').fold(name))
        check(!collision || collision === key, 'Name already in use. Keep both versions separate.')
        const prior = db.get('nativeFiles', key)
        check(!prior?.pendingAlias, 'Finish the pending version first.')
        if (verified) {
          check(verified.size === meta.size && !prior, 'This file is already mapped or has changed.')
          await recheck({ id: receipt })
          const after = await range(r, { path })
          check(
            after.version === meta.version && after.size === meta.size,
            'The provider version changed during migration.'
          )
        }
        const x =
          prior ||
          db.put('nativeFiles', {
            id: key,
            route: r.key,
            path,
            name,
            ...meta,
            clean: false,
            ...(verified ? { receipt, hash: verified.hash } : {}),
          })
        const result = await inspect(x, 'add')
        if (!verified) return result
        const reopened = await inspect(result)
        check(
          reopened.clean && !reopened.missing,
          'Review the changed placeholder. Originals and shortcuts were kept.'
        )
        db.put('activity', {
          id: uid(),
          type: 'Cloud Files mapping',
          account: id,
          grant,
          source: path,
          target: p.join(folder(r), name),
          receipt,
          version: meta.version,
          time: Date.now(),
          size: meta.size,
        })
        return reopened
      }
      const x = db.get('nativeFiles', file)
      check(x && !x.pendingAlias && x.route === r.key && relative(x.name))
      if (op === 'keepStage') return edit.separate(r, x)
      if (op === 'saveVersion' && db.get('nativeEdits', x.id)) return edit.send(r, x, true)
      const before = await inspect(x)
      if (op === 'verifyLink') {
        check(
          before.clean && before.fileId && before.receipt && before.hash,
          'Review this placeholder. Original kept.'
        )
        const current = await range(r, before)
        check(
          current.version === before.version && current.size === before.size,
          'Remote version changed. Original kept.'
        )
        const after = await inspect(before)
        check(after.clean, 'Local changes detected. Original kept.')
        return after
      }
      if (op === 'saveVersion') return edit.send(r, before, true)
      if (op === 'export') {
        require('./scope').protect(destination, db, root)
        const target = free(p.join(ordinary(destination), p.posix.basename(x.name)))
        const source = p.join(folder(r), x.name)
        const original = fs.lstatSync(source, { bigint: true })
        check(
          !original.isSymbolicLink() &&
            original.nlink === 1n &&
            original.ino === BigInt.asUintN(64, BigInt(before.fileId))
        )
        await fs.promises.copyFile(source, target, fs.constants.COPYFILE_EXCL)
        const digest = async (name) => {
          const h = c.createHash('sha256')
          for await (const part of fs.createReadStream(name)) h.update(part)
          return h.digest('hex')
        }
        const sum = await digest(target)
        check(
          sum === (await digest(source)) &&
            fs.lstatSync(source, { bigint: true }).mtimeNs === original.mtimeNs,
          'Edited during export. Inspect both copies.'
        )
        const refreshed = await inspect(x)
        if (!refreshed.clean) db.put('nativeFiles', { ...refreshed, exported: sum })
        db.put('activity', {
          id: uid(),
          type: 'Cloud Files export',
          source,
          target,
          time: Date.now(),
          hash: sum,
          size: Number(original.size),
        })
        return target
      }
      check(['pin', 'unpin', 'release'].includes(op) && before.clean, 'Export local changes first.')
      if (op === 'pin') {
        const stamp = generation
        if (!before.pinned) require('./pins').reserve(db, x.size)
        const disk = fs.statfsSync(root)
        check(
          disk.bavail * disk.bsize >= Math.max(0, x.size - before.bytes) + 2 ** 30,
          'Insufficient space for this pin and the 1 GiB write reserve.'
        )
        const pending = await inspect({ ...before, pinVerified: null }, 'pin')
        check(
          stamp === generation && pending.clean && pending.pinned && pending.bytes >= pending.size,
          'Pin incomplete.'
        )
        const verified = await range(r, pending, 0, 0, true)
        check(stamp === generation, 'Verification stopped.')
        const result = await live.command('verify', pending, verified.digest)
        check(
          stamp === generation &&
            result.fileId === pending.fileId &&
            result.clean &&
            result.pinned &&
            result.bytes >= pending.size,
          'Pin changed during verification.'
        )
        const latest = db.get('nativeFiles', pending.id)
        check(
          latest && !latest.missing && latest.version === pending.version,
          'Pin changed during verification.'
        )
        const pinVerified = Date.now()
        return db.atomic(() => {
          db.put('activity', {
            id: uid(),
            type: 'Verified Cloud Files pin',
            time: pinVerified,
            account: r.account,
            source: pending.path,
            size: pending.size,
            hash: verified.digest,
            version: pending.version,
          })
          return db.put('nativeFiles', { ...latest, ...result, pinVerified, hash: verified.digest })
        })
      }
      if (op === 'release') {
        const stamp = generation
        check(!before.pinned, 'Unpin first.')
        check(before.bytes >= x.size, 'Only fully downloaded versions can be released.')
        const revision = await range(r, x)
        check(
          stamp === generation &&
            revision.version === x.version &&
            revision.size === x.size &&
            !changed.has(x.id),
          'Remote or local version changed. Keep the local copy.'
        )
      }
      return inspect(before, op)
    } finally {
      working = false
      notify()
    }
  }
  return {
    status,
    action,
    close,
    track,
    cancel: () => {
      generation++
    },
    busy: () => working || !!waiting,
    enabled: () => !!current()?.enabled,
    connected: () => !!live,
  }
}
module.exports = cloudRoot
