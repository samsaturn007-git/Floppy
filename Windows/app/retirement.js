// A move may lose the process before the shortcut is published, after it
// appears, or after Shell has moved the file. Never replay a deletion.
const fs = require('fs'),
  p = require('path')
const { check, uid, stamp, reviewedFile } = require('./files')

function link(shell, job) {
  const { shortcut, cloudTarget } = job
  check(
    p.dirname(shortcut) === p.dirname(job.source) && !fs.existsSync(shortcut),
    'Shortcut already exists. Original kept.'
  )
  const stage = p.join(p.dirname(shortcut), '.floppy-' + uid() + '.lnk')
  let identity
  try {
    check(
      shell.writeShortcutLink(stage, 'create', { target: cloudTarget }),
      'Could not stage a shortcut. Original kept.'
    )
    identity = reviewedFile(stage)
    check(shell.readShortcutLink(stage).target === cloudTarget, 'Shortcut target changed. Original kept.')
    // NTFS hard link creation fails atomically on a conflicting name.
    fs.linkSync(stage, shortcut)
    check(stamp(shortcut) === identity)
  } finally {
    if (identity && fs.existsSync(stage) && stamp(stage) === identity) fs.unlinkSync(stage)
  }
  return reviewedFile(shortcut, identity)
}
function ownedLink(shell, job) {
  if (!job.shortcutIdentity) return false
  try {
    return (
      reviewedFile(job.shortcut, job.shortcutIdentity) === job.shortcutIdentity &&
      shell.readShortcutLink(job.shortcut).target === job.cloudTarget
    )
  } catch {
    return false
  }
}
function reconcile(db, job, recoverable) {
  let type = 'Recycle'
  if (!recoverable) {
    try {
      type =
        stamp(job.source) === job.identity ? 'Move stopped · original retained' : 'Review interrupted move'
    } catch (e) {
      if (e.code !== 'ENOENT') type = 'Review interrupted move'
    }
  }
  return db.atomic(() => {
    db.drop('intents', job.id)
    return db.put('activity', { ...job, type, recoverable })
  })
}
module.exports = { link, ownedLink, reconcile }
