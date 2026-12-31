const fs = require('node:fs')
const p = require('node:path')
const { check, uid, reviewedFile, digest, free, child, staged, write, read, block } = require('./files')
const { protect } = require('./scope')

// A complete prefix alone cannot authorize export. The independent remote
// readback must already be durable. Never consume or edit the queued job.
function recoveryCopy({ db, root, progress }, { id, folder }) {
  const j = db.get('transfers', id)
  check(
    j?.verified === true &&
      j.size === j.offset &&
      Number.isSafeInteger(j.size) &&
      j.size >= 0 &&
      /^[0-9a-f]{64}$/.test(j.prefix) &&
      (!j.expected || j.expected === j.prefix),
    'Only fully verified downloads can be saved offline.'
  )
  protect(folder, db, root)
  const original = reviewedFile(j.tmp)
  check(
    p.dirname(j.tmp) === p.dirname(j.target) &&
      p.basename(j.tmp).startsWith('.floppy-') &&
      original.startsWith(j.identity + ':' + j.size + ':'),
    'Staging file changed. Keep both paths.'
  )
  const dest = free(child(folder, p.posix.basename(j.path)))
  const disk = fs.statfsSync(folder)
  check(disk.bavail * disk.bsize >= j.size, 'Choose a destination with more free space.')
  staged(
    dest,
    (fd) => {
      const input = fs.openSync(j.tmp, 'r')
      try {
        for (let offset = 0; offset < j.size; offset += block) {
          progress(offset, j.size, 'Saving verified bytes')
          write(fd, read(input, Math.min(block, j.size - offset), offset))
        }
        progress(j.size, j.size, 'Checking saved copy')
        reviewedFile(j.tmp, original)
        const current = db.get('transfers', id)
        check(
          current?.verified && current.prefix === j.prefix && current.identity === j.identity,
          'Transfer changed.'
        )
      } finally {
        fs.closeSync(input)
      }
    },
    j.prefix,
    true
  )
  check(digest(dest, progress) === j.prefix, 'Saved copy changed. The queued transfer remains intact.')
  return db.put('activity', {
    type: 'Recovered download',
    id: uid(),
    source: j.path,
    target: dest,
    size: j.size,
    account: j.account,
    version: j.version,
    hash: j.prefix,
    time: Date.now(),
    transfer: j.id,
  })
}
module.exports = recoveryCopy
