// The original remote revision is immutable. A save gets a new archive name.
// Journal both identities before changing the on-disk CFAPI identity.
const fs = require('node:fs'),
  p = require('node:path'),
  c = require('node:crypto')
const { check, uid, reviewedFile, safe } = require('./files')
const hash = (values) => c.hash('sha256', JSON.stringify(values))
const file = (root, token) => p.join(root, 'Edit-' + token + '.part')
function permitted(db, root, job) {
  const edit = db.get('nativeEdits', job.nativeEdit)
  const route = db.get('nativeRoute', job.account) || db.get('nativeRoute', 'current')
  return !!(
    edit &&
    route?.enabled &&
    route.key === edit.route &&
    job.account === route.account &&
    edit.job === job.id &&
    edit.source === job.source &&
    job.source === file(root, edit.token) &&
    job.identity === edit.identity &&
    job.grant === route.grant &&
    job.session &&
    job.hash === edit.digest
  )
}
async function digest(source) {
  const sum = c.createHash('sha256')
  for await (const chunk of fs.createReadStream(source)) sum.update(chunk)
  return sum.digest('hex')
}
function edits({ root, db, command, account, range, recheck, upload, resume, network, notify }) {
  function linked(r) {
    return db.list('nativeEdits').filter((j) => j.route === r.key)
  }
  async function complete(r, x, j) {
    const next = db.get('nativeFiles', j.next)
    check(next?.pendingAlias === x.id && next.fileId === x.fileId)
    let result
    try {
      result = await command('state', next)
    } catch {
      const old = await command('state', x)
      check(old.fileId === x.fileId && !old.clean, 'The local version changed. Keep both versions.')
      await recheck({ id: j.job })
      const after = await range(r, { path: next.path })
      check(
        after.version === next.version && after.size === next.size,
        'Cloud version changed during verification. Keep both versions.'
      )
      result = await command('commit', x, j.digest, next.id)
    }
    check(result.fileId === x.fileId, 'Placeholder identity changed.')
    const mapped = { ...next, ...result, seen: Date.now(), pendingAlias: null, missing: false }
    db.atomic(() => {
      db.put('nativeFiles', mapped)
      db.drop('nativeFiles', x.id)
      db.drop('nativeEdits', j.id)
      db.put('activity', {
        id: uid(),
        type: 'Cloud Files version',
        receipt: j.job,
        source: x.path,
        remote: mapped.path,
        account: r.account,
        time: Date.now(),
        size: mapped.size,
        hash: j.digest,
      })
    })
    try {
      reviewedFile(j.source, j.identity)
      if ((await digest(j.source)) === j.digest) {
        reviewedFile(j.source, j.identity)
        fs.unlinkSync(j.source)
      }
    } catch {}
    return mapped
  }
  async function send(r, x, manual = false) {
    let j = db.get('nativeEdits', x.id)
    try {
      const a = account(r)
      check(a.subject === r.subject && !a.direct)
      if (j?.next) return await complete(r, x, j)
      if (!j) {
        check(!x.missing && !x.clean && x.fileId && !x.creating, 'Refresh this changed file first.')
        const token = hash([uid(), x.id])
        const source = file(root, token)
        j = db.put('nativeEdits', {
          id: x.id,
          route: r.key,
          token,
          source,
          job: uid(),
          created: Date.now(),
          phase: 'Capturing',
        })
        await command('snapshot', x, token)
        const identity = reviewedFile(source)
        const sum = await digest(source)
        reviewedFile(source, identity)
        j = db.put('nativeEdits', {
          ...j,
          identity,
          size: fs.statSync(source).size,
          digest: sum,
          phase: 'Staged',
        })
      }
      check(j.digest, 'Interrupted capture. Keep the partial file and start a new version.')
      let receipt = db.get('activity', j.job)
      if (!receipt) {
        reviewedFile(j.source, j.identity)
        await network()
        const pending = db.get('uploads', j.job)
        if (pending) {
          check(manual, 'Resume this transfer in Activity.')
          await resume({ id: j.job })
        } else {
          check(j.phase === 'Staged', 'Previous upload stopped. Review its stage before starting again.')
          j = db.put('nativeEdits', { ...j, phase: 'Uploading' })
          await upload(
            {
              id: r.account,
              path: j.source,
              output: safe(p.posix.basename(x.name)),
              nativeEdit: x.id,
              jobId: j.job,
            },
            j.digest
          )
        }
        receipt = db.get('activity', j.job)
      }
      check(
        receipt?.type === 'Verified upload' &&
          receipt.subject === r.subject &&
          receipt.account === r.account &&
          receipt.grant === r.grant &&
          receipt.hash === j.digest &&
          receipt.source === j.source,
        'The upload does not match this edit.'
      )
      const meta = await range(r, { path: receipt.remote })
      check(meta.size === receipt.size)
      const id = hash([r.key, receipt.remote, meta.version])
      check(id !== x.id && !db.get('nativeFiles', id), 'Review the existing remote version.')
      const next = {
        ...x,
        ...meta,
        id,
        path: receipt.remote,
        hash: receipt.hash,
        receipt: receipt.id,
        origin: x.origin || x.path,
        originVersion: x.originVersion || x.version,
        pendingAlias: x.id,
        pinned: false,
        pinVerified: null,
      }
      db.atomic(() => {
        db.put('nativeFiles', next)
        j = db.put('nativeEdits', { ...j, next: id, phase: 'Rebinding', error: null })
      })
      return await complete(r, x, j)
    } catch (err) {
      if (j && db.get('nativeEdits', j.id))
        db.put('nativeEdits', { ...j, error: err.message, attempted: Date.now() })
      throw err
    } finally {
      notify()
    }
  }
  async function separate(r, x) {
    const j = db.get('nativeEdits', x.id)
    check(j?.route === r.key && !db.get('uploads', j.job), 'Finish or forget the pending upload first.')
    const old = await command('state', x)
    check(old.fileId === x.fileId, 'Refresh the current placeholder first.')
    db.atomic(() => {
      if (j.next) db.drop('nativeFiles', j.next)
      db.put('activity', {
        id: uid(),
        type: 'Cloud Files stage retained',
        source: j.source,
        account: r.account,
        time: Date.now(),
        receipt: j.job,
      })
      db.drop('nativeEdits', x.id)
    })
  }
  return { linked, send, separate }
}
module.exports = { edits, permitted }
