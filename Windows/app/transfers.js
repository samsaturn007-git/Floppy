// A checkpoint is bound to an account, an immutable remote version and a
// private staging file. Recheck both ends before resuming or publishing.
const fs = require('fs'),
  p = require('path'),
  c = require('crypto')
const {
  check,
  uid,
  safe,
  ordinary,
  child,
  free,
  stamp,
  reviewedFile,
  publish,
  write,
  read,
} = require('./files')
const chunk = 8 * 1024 * 1024
function transfers({ db, run, remote, notify, root }) {
  const active = new Set()
  const paused = new Set()
  function running(j) {
    check(!paused.has(j.id), 'Paused. Resume from Activity.')
  }
  async function localDigest(j, path) {
    const before = reviewedFile(path)
    const hash = c.createHash('sha256')
    let done = 0
    for await (const bytes of fs.createReadStream(path, { highWaterMark: 1024 * 1024 })) {
      running(j)
      hash.update(bytes)
      done += bytes.length
      if (done % chunk < bytes.length)
        notify({ progress: { label: 'Checking local bytes', done, total: j.size } })
    }
    running(j)
    reviewedFile(path, before)
    return hash.digest('hex')
  }
  async function resume(j) {
    check(j && !active.has(j.id), 'Download missing or already running.')
    active.add(j.id)
    try {
      return await transfer(j)
    } finally {
      active.delete(j.id)
      paused.delete(j.id)
    }
  }
  async function version(source) {
    const value = JSON.parse(await run(['lsjson', source, '--stat', '--hash']))
    check(!value.IsDir && Number.isSafeInteger(value.Size) && value.Size >= 0, 'Select one file.')
    return { size: value.Size, version: JSON.stringify([value.ID, value.ModTime, value.Size, value.Hashes]) }
  }
  function save(j) {
    db.put('transfers', j)
  }
  async function finish(j) {
    if (j.pin) {
      check(
        p.dirname(j.target) === p.join(root, 'Offline') && (await localDigest(j, j.target)) === j.prefix,
        'Offline readback failed. Preserve both copies.'
      )
      fs.chmodSync(j.target, 0o444)
    }
    db.atomic(() => {
      db.put('activity', {
        id: j.id,
        type: j.pin ? 'Offline' : 'Verified download',
        ...(j.pin ? { pin: true, grant: j.grant, accountName: j.accountName, remote: j.path } : {}),
        source: j.path,
        account: j.account,
        receipt: j.receipt,
        version: j.version,
        target: j.target,
        hash: j.prefix,
        size: j.size,
        time: Date.now(),
      })
      db.drop('transfers', j.id)
    })
    return j.target
  }
  function directory(folder) {
    const s = fs.statSync(ordinary(folder), { bigint: true })
    check(s.isDirectory(), 'Reconnect the original destination.')
    return [s.dev, s.ino].join(':')
  }
  function destination(j) {
    const folder = p.dirname(j.target)
    check(
      p.dirname(j.tmp) === folder && (!j.parent || directory(folder) === j.parent),
      'Destination folder changed. Reconnect the original disk.'
    )
    if (!j.verified) {
      const disk = fs.statfsSync(folder)
      check(
        disk.bavail * disk.bsize >= j.size - j.offset,
        'Not enough local space. Free space before resuming.'
      )
    }
  }
  async function transfer(j) {
    destination(j)
    // The receipt was flushed after independent readback. Finishing local
    // publication must not require a live token or a second download.
    if (j.verified) {
      check(j.offset === j.size && (!j.expected || j.expected === j.prefix))
      if (fs.existsSync(j.target)) {
        check((await localDigest(j, j.target)) === j.prefix, 'Published copy changed. Check the destination.')
      } else {
        const s = fs.lstatSync(ordinary(j.tmp), { bigint: true })
        check(
          s.isFile() &&
            s.nlink === 1n &&
            [s.dev, s.ino].join(':') === j.identity &&
            (await localDigest(j, j.tmp)) === j.prefix,
          'Verified staging file changed.'
        )
        destination(j)
        publish(j.tmp, j.target)
      }
      return finish(j)
    }
    if (j.grant)
      check(
        db.get('accounts', j.account)?.grant === j.grant,
        'Account authorization changed. Partial copy kept.'
      )
    const source = remote(j.account, j.path)
    check((await version(source)).version === j.version, 'Remote version changed. Start a new transfer.')
    ordinary(p.dirname(j.target))
    check(!fs.existsSync(j.target), 'Destination is occupied. Keep both versions.')
    const s = fs.lstatSync(j.tmp, { bigint: true })
    check(
      s.isFile() &&
        s.nlink === 1n &&
        [s.dev, s.ino].join(':') === j.identity &&
        Number(s.size) >= j.offset &&
        Number(s.size) <= Math.min(j.size, j.offset + chunk),
      'Partial file changed.'
    )
    const volume = fs.statfsSync(p.dirname(j.target))
    check(
      volume.bavail * volume.bsize >= j.size - Number(s.size),
      'Free space is insufficient. Keep the partial copy.'
    )
    const hash = c.createHash('sha256')
    if (j.offset)
      for await (const bytes of fs.createReadStream(j.tmp, { end: j.offset - 1 })) {
        running(j)
        hash.update(bytes)
      }
    check(hash.copy().digest('hex') === j.prefix, 'Partial file contents changed.')
    // A crash between write and SQLite commit can leave one unrecorded tail.
    // Never truncate it. Compare that prefix against the same remote range.
    let tail = Number(s.size) - j.offset
    running(j)
    const fd = fs.openSync(j.tmp, 'a+')
    try {
      while (j.offset < j.size) {
        const n = Math.min(chunk, j.size - j.offset)
        notify({ progress: { label: 'Downloading', done: j.offset, total: j.size } })
        const bytes = await run(
          ['cat', source, '--offset', String(j.offset), '--count', String(n)],
          [],
          '',
          true
        )
        running(j)
        check(bytes.length === n, 'Incomplete range. Resume in Activity.')
        const current = fs.fstatSync(fd, { bigint: true })
        check(
          current.nlink === 1n &&
            [current.dev, current.ino].join(':') === j.identity &&
            Number(current.size) === j.offset + tail,
          'Partial file changed.'
        )
        if (tail)
          check(
            bytes.subarray(0, tail).equals(read(fd, tail, j.offset)),
            'Uncommitted bytes differ. Preserve the partial file.'
          )
        write(fd, bytes.subarray(tail))
        tail = 0
        fs.fsyncSync(fd)
        hash.update(bytes)
        j.prefix = hash.copy().digest('hex')
        j.offset += n
        save(j)
      }
    } finally {
      fs.closeSync(fd)
    }
    check(
      (await version(source)).version === j.version,
      'Remote version changed. Keep the partial file for review.'
    )
    const identity = stamp(j.tmp)
    check((await localDigest(j, j.tmp)) === j.prefix, 'Local readback failed.')
    // Independent remote readback protects against servers ignoring Range and
    // weak metadata on WebDAV. Use bounded buffers even for multi-GiB objects.
    const remoteHash = c.createHash('sha256')
    let verified = 0
    await run(['cat', source], [], '', (part) => {
      remoteHash.update(part)
      verified += part.length
      if (verified % chunk < part.length)
        notify({ progress: { label: 'Verifying download', done: verified, total: j.size } })
    })
    check(
      verified === j.size &&
        (!j.expected || j.expected === j.prefix) &&
        remoteHash.digest('hex') === j.prefix &&
        stamp(j.tmp) === identity &&
        (await version(source)).version === j.version,
      'Readback failed.'
    )
    check(
      !j.grant || db.get('accounts', j.account)?.grant === j.grant,
      'Authorization changed. Check the partial copy.'
    )
    if (process.platform === 'win32')
      fs.writeFileSync(j.tmp + ':Zone.Identifier', '[ZoneTransfer]\r\nZoneId=3\r\n')
    running(j)
    j.verified = true
    save(j)
    destination(j)
    publish(j.tmp, j.target)
    return finish(j)
  }
  async function verifyPin(j) {
    const account = db.get('accounts', j.account)
    check(
      j.pin && j.type === 'Offline' && !j.removed && j.grant && account?.grant === j.grant,
      'Reconnect the original account or keep this offline copy.'
    )
    return verifyRemote(j, j.path || j.source)
  }
  async function verifyRemote(j, path) {
    const source = remote(j.account, path)
    const same = async () =>
      check(
        (await version(source)).version === j.version && db.get('accounts', j.account)?.grant === j.grant,
        'Remote version changed. Keep this snapshot.'
      )
    await same()
    const hash = c.createHash('sha256')
    let done = 0
    await run(['cat', source], [], '', (bytes) => {
      hash.update(bytes)
      done += bytes.length
      if (done % chunk < bytes.length)
        notify({ progress: { label: 'Checking original', done, total: j.size } })
    })
    check(done === j.size && hash.digest('hex') === j.hash, 'Remote readback changed. Keep this snapshot.')
    await same()
    running(j)
  }
  async function recheck({ id }) {
    const j = db.get('activity', id)
    check(
      j?.type === 'Verified upload' &&
        j.version &&
        j.grant &&
        j.grant === db.get('accounts', j.account)?.grant &&
        !active.has(id),
      'Connect the original account and choose a verified upload.'
    )
    active.add(id)
    try {
      await verifyRemote(j, j.remote)
      const latest = db.get('activity', id)
      check(latest?.hash === j.hash && latest.version === j.version)
      db.put('activity', { ...latest, rechecked: Date.now() })
    } finally {
      active.delete(id)
      paused.delete(id)
    }
  }
  async function download({ id, path, folder, receipt }, pin = false) {
    const prior = receipt && db.get('activity', receipt)
    if (receipt)
      check(
        prior &&
          prior.account === id &&
          prior.remote === path &&
          prior.hash &&
          (!prior.grant || prior.grant === db.get('accounts', id)?.grant),
        'Check the original receipt.'
      )
    const meta = await version(remote(id, path))
    if (prior?.version)
      check(
        prior.version === meta.version,
        'Remote version changed. Choose a separate download to keep both.'
      )
    const account = db.get('accounts', id)
    if (pin) {
      check(account?.grant && !account.path, 'Choose a connected cloud account.')
      check(!/\.floppykit$/i.test(path), 'Store recovery kits separately.')
      folder = p.join(root, 'Offline')
      fs.mkdirSync(folder, { recursive: true })
      ordinary(folder)
      const stat = fs.statfsSync(folder)
      check(stat.bavail * stat.bsize >= meta.size, 'Not enough space for this snapshot.')
    }
    const parent = directory(folder)
    const disk = fs.statfsSync(folder)
    check(disk.bavail * disk.bsize >= meta.size, 'Not enough local space for a complete download.')
    const target = free(child(folder, safe(p.posix.basename(path)))),
      tmp = p.join(folder, '.floppy-' + uid() + '.part')
    const j = db.atomic(() => {
      if (pin) {
        require('./pins').reserve(db, meta.size)
        const duplicate = (x) =>
          x.pin &&
          x.account === id &&
          (x.path || x.source) === path &&
          x.version === meta.version &&
          !x.removed
        check(
          !db.list('activity').some(duplicate) && !db.list('transfers').some(duplicate),
          'This version is already saved or in Activity.'
        )
      }
      fs.writeFileSync(tmp, '', { mode: 0o600, flag: 'wx' })
      const s = fs.lstatSync(tmp, { bigint: true })
      return db.put('transfers', {
        ...(pin ? { pin: true, accountName: account.name } : {}),
        id: uid(),
        account: id,
        grant: db.get('accounts', id)?.grant,
        receipt,
        expected: prior?.hash,
        schema: 1,
        parent,
        path,
        target,
        tmp,
        ...meta,
        identity: [s.dev, s.ino].join(':'),
        offset: 0,
        prefix: c.hash('sha256', ''),
      })
    })
    return resume(j)
  }
  return {
    download,
    recheck,
    pin: ({ id, path }) => download({ id, path }, true),
    verifyPin,
    resume: ({ id }) => resume(db.get('transfers', id)),
    forget: ({ id }) => {
      check(!active.has(id), 'Pause the download first.')
      db.drop('transfers', id)
    },
    pauseDownloads() {
      for (const id of active) paused.add(id)
    },
    downloading: () => active.size > 0,
  }
}
module.exports = transfers
