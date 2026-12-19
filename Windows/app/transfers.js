// A checkpoint is bound to an account, an immutable remote version and a
// private staging file. Recheck both ends before resuming or publishing.
const fs = require('fs'),
  p = require('path'),
  c = require('crypto')
const { check, uid, safe, ordinary, child, free, stamp, digest, publish, write } = require('./files')
const chunk = 8 * 1024 * 1024
function transfers({ db, run, remote, notify }) {
  async function version(source) {
    const value = JSON.parse(await run(['lsjson', source, '--stat', '--hash']))
    check(!value.IsDir && Number.isSafeInteger(value.Size) && value.Size >= 0, 'Select one file.')
    return { size: value.Size, version: JSON.stringify([value.ID, value.ModTime, value.Size, value.Hashes]) }
  }
  function save(j) {
    db.put('transfers', j)
  }
  async function resume(j) {
    const source = remote(j.account, j.path)
    check((await version(source)).version === j.version, 'Remote version changed. Start a new transfer.')
    ordinary(p.dirname(j.target))
    check(!fs.existsSync(j.target), 'Destination is occupied. Keep both versions.')
    const s = fs.lstatSync(j.tmp, { bigint: true })
    check(
      s.isFile() && s.nlink === 1n && [s.dev, s.ino].join(':') === j.identity && Number(s.size) === j.offset,
      'Partial file changed.'
    )
    const hash = c.createHash('sha256')
    for await (const bytes of fs.createReadStream(j.tmp)) hash.update(bytes)
    check(hash.copy().digest('hex') === j.prefix, 'Partial file contents changed.')
    const fd = fs.openSync(j.tmp, 'a')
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
        check(bytes.length === n, 'Incomplete range. Resume in Activity.')
        write(fd, bytes)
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
    check(digest(j.tmp) === j.prefix, 'Local readback failed.')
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
      remoteHash.digest('hex') === j.prefix &&
        stamp(j.tmp) === identity &&
        (await version(source)).version === j.version,
      'Readback failed.'
    )
    if (process.platform === 'win32')
      fs.writeFileSync(j.tmp + ':Zone.Identifier', '[ZoneTransfer]\r\nZoneId=3\r\n')
    const target = publish(j.tmp, j.target)
    db.drop('transfers', j.id)
    return target
  }
  async function download({ id, path, folder }) {
    const meta = await version(remote(id, path))
    const target = free(child(folder, safe(p.posix.basename(path)))),
      tmp = p.join(folder, '.floppy-' + uid() + '.part')
    fs.writeFileSync(tmp, '', { mode: 0o600, flag: 'wx' })
    const s = fs.lstatSync(tmp, { bigint: true })
    const j = {
      id: uid(),
      account: id,
      path,
      target,
      tmp,
      ...meta,
      identity: [s.dev, s.ino].join(':'),
      offset: 0,
      prefix: c.hash('sha256', ''),
    }
    save(j)
    return resume(j)
  }
  return {
    download,
    resume: ({ id }) => resume(db.get('transfers', id)),
    forget: ({ id }) => db.drop('transfers', id),
  }
}
module.exports = transfers
