// A transfer owns exactly one object name for its entire lifetime. Recovery is
// copy-only. An interrupted review can never authorize retirement on restart.
const fs = require('node:fs'),
  p = require('node:path'),
  c = require('node:crypto')
const { check, uid, safe, reviewedFile, ordinary } = require('./files')
const providers = ['Google Drive', 'OneDrive', 'Dropbox', 'Box', 'WebDAV', 'Nextcloud', 'pCloud', 'Drime']
function uploads({ db, root, run, remote, notify, allowed = () => true }) {
  let current, stream, stopped
  const save = (j, phase, extra = {}) => {
    Object.assign(j, extra, { phase, updated: Date.now() })
    db.put('uploads', j)
    notify({ changed: true })
  }
  function active(j) {
    check(!stopped, 'Paused. Resume from Activity.')
    check(!db.get('accounts', j.account)?.recoveryOnly, 'Account is in recovery-only mode.')
    check(
      !j.grant || db.get('accounts', j.account)?.grant === j.grant,
      'Account authorization changed. Keep the original.'
    )
    if (j.parent) {
      const s = fs.statSync(ordinary(p.dirname(j.source)), { bigint: true })
      check(j.parent === [s.dev, s.ino].join(':'), 'Source folder changed. Review the original again.')
    }
    check(allowed(j), 'Account or file access changed. Review the original.')
    reviewedFile(j.source, j.identity)
    return remote(j.account, j.path)
  }
  async function hash(j) {
    const h = c.createHash('sha256')
    let bytesRead = 0
    stream = fs.createReadStream(j.source)
    try {
      for await (const bytes of stream) {
        h.update(bytes)
        bytesRead += bytes.length
        if (bytesRead % 2 ** 23 < bytes.length)
          notify({ progress: { label: 'Checking original', done: bytesRead, total: j.size } })
      }
    } finally {
      stream = null
    }
    active(j)
    return h.digest('hex')
  }
  async function execute(j, expected) {
    check(!current && j && j.phase !== 'Verified', 'Review one unfinished transfer at a time.')
    check(!j.until || Date.now() >= j.until, 'The provider requested a pause. Try again later.')
    const started = Date.now()
    current = j
    stopped = false
    const ticket = p.join(root, 'Upload-' + j.id + '.bin')
    let reply
    try {
      const destination = active(j)
      const digest = await hash(j)
      check(
        (!expected || expected === digest) && (!j.hash || j.hash === digest),
        'Remote verification failed. Original kept.'
      )
      reply = fs.mkdtempSync(p.join(ordinary(root), '.transfer-'))
      const env = { FLOPPY_TRANSFER_REPLY: reply }
      if (j.session) {
        const subject = (
          await run(['floppy-identity', j.account + ':', '--retries', '1'], [], '', false, env)
        ).trim()
        check(
          /^[0-9a-f]{64}$/.test(subject) && (!j.subject || j.subject === subject),
          'The account identity changed.'
        )
        j.subject = subject
        const account = db.get('accounts', j.account)
        check(account && (!account.subject || account.subject === subject), 'Account identity changed.')
        if (j.placement && account.detected) {
          const ownership = (
            await run(['floppy-owner', j.account + ':', '--retries', '1'], [], '', false, env)
          ).trim()
          if (ownership === 'Work')
            db.put('accounts', { ...account, detected: 'Work', owner: 'Work', preferred: false })
          check(
            ownership !== 'Work' && ['Unknown', 'Personal'].includes(ownership),
            'Account ownership changed. Keep the original.'
          )
        }
        if (!account.subject) db.put('accounts', { ...account, subject })
      }
      active(j)
      const reconcile = j.sent && (!j.session || j.committed)
      save(j, 'Uploading', { hash: digest, sent: true })
      if (!reconcile) {
        if (j.session) {
          await run(['floppy-upload', j.account + ':', j.path, j.source, '--retries', '1'], [], '', false, {
            ...env,
            FLOPPY_UPLOAD_STATE: ticket,
            FLOPPY_UPLOAD_BINDING: [j.id, j.account, j.subject, j.path].join('|'),
            FLOPPY_UPLOAD_DIGEST: digest,
          })
        } else
          await run(['copyto', j.source, destination, '--immutable', '--retries', '1'], [], '', false, env)
      }
      save(j, 'Checking', { committed: true })
      active(j)
      const version = async () => {
        const x = JSON.parse(
          await run(['lsjson', destination, '--stat', '--hash', '--retries', '1'], [], '', false, env)
        )
        check(!x.IsDir && x.Size === j.size, 'Remote size changed. Keep both versions.')
        return JSON.stringify([x.ID, x.ModTime, x.Size, x.Hashes])
      }
      const prior = await version()
      save(j, 'Checking', { version: prior, committed: true })
      active(j)
      const h = c.createHash('sha256')
      let count = 0
      await run(
        ['cat', destination, '--retries', '1'],
        [],
        '',
        (bytes) => {
          h.update(bytes)
          count += bytes.length
          if (count % 2 ** 22 < bytes.length)
            notify({ progress: { label: 'Checking upload', done: count, total: j.size } })
        },
        env
      )
      check(
        count === j.size &&
          h.digest('hex') === digest &&
          (await version()) === prior &&
          (await hash(j)) === digest,
        'Remote verification failed. Original kept.'
      )
      active(j)
      db.atomic(() => {
        db.put('activity', {
          id: j.id,
          type: 'Verified upload',
          batch: j.batch,
          entry: j.entry,
          identity: j.identity,
          grant: j.grant,
          subject: j.subject,
          parent: j.parent,
          elapsed: Date.now() - started,
          resumed: !!j.resumed,
          source: j.source,
          account: j.account,
          remote: j.path,
          version: prior,
          size: j.size,
          time: Date.now(),
          hash: digest,
        })
        db.drop('uploads', j.id)
      })
      try {
        fs.unlinkSync(ticket)
      } catch {}
      return j.path
    } catch (e) {
      if (!j.sent && expected && !stopped && !reply) {
        db.drop('uploads', j.id)
        throw e
      }
      let status = 0,
        until = 0
      try {
        ;({ status, until } = JSON.parse(fs.readFileSync(p.join(reply, 'reply.json'))))
      } catch {}
      const uncertain =
        !stopped &&
        j.sent &&
        !j.session &&
        j.attempts < 4 &&
        ![401, 403, 409, 412, 507].includes(status) &&
        !/verification failed|changed|paused/i.test(e.message)
      const retry =
        !stopped &&
        !/verification failed|changed|paused/i.test(e.message) &&
        ([408, 425, 429].includes(status) ||
          (status >= 500 && status !== 507) ||
          (j.session && [404, 410].includes(status) && j.sent) ||
          (j.session && status === 0 && /Cloud operation failed/.test(e.message))) &&
        j.attempts < 6
      if (retry)
        until = Math.max(
          until || 0,
          Date.now() + Math.round(Math.min(300000, 2000 * 2 ** j.attempts) * (1 + Math.random() / 4))
        )
      save(
        j,
        stopped
          ? 'Paused'
          : retry
            ? 'Waiting'
            : status === 401
              ? 'Sign in again'
              : [409, 412].includes(status)
                ? 'Conflict'
                : 'Action needed',
        {
          status,
          until,
          reconcileAt: uncertain ? Math.max(until || 0, Date.now() + 5000 * 2 ** j.attempts) : null,
          attempts: j.attempts + 1,
        }
      )
      throw e
    } finally {
      current = null
      if (reply) fs.rmSync(reply, { recursive: true, force: true })
    }
  }
  return {
    upload({ id, path, dir, planned, placement, output, batch, entry, nativeEdit, jobId }, expected) {
      check(!current, 'An upload is in progress.')
      const a = db.get('accounts', id),
        identity = reviewedFile(path),
        size = fs.statSync(path).size
      check(a && !/\.floppykit$/i.test(path), 'Choose an ordinary file and account.')
      check(!a.recoveryOnly, 'Account is in recovery-only mode.')
      check(!placement || size > 0, 'Choose a nonempty file.')
      const session = !!(size && !dir && !a.direct && providers.includes(a.provider))
      const key = nativeEdit ? jobId : uid()
      if (nativeEdit)
        check(session && /^[A-F0-9-]{36}$/.test(key) && !db.get('activity', key) && !db.get('uploads', key))
      const name = session
        ? 'Floppy Archive/' + (planned || key) + '/' + safe(output ?? p.basename(path))
        : [dir, key + p.extname(path)].filter(Boolean).join('/')
      remote(id, name)
      const parent = fs.statSync(ordinary(p.dirname(path)), { bigint: true })
      const j = {
        schema: 1,
        nativeEdit,
        parent: [parent.dev, parent.ino].join(':'),
        id: key,
        hash: expected,
        source: path,
        identity,
        size,
        path: name,
        account: id,
        grant: a.grant,
        session,
        attempts: 0,
        placement,
        batch,
        entry,
      }
      save(j, 'Preparing')
      return execute(j, expected)
    },
    resumeUpload: ({ id }) => {
      const job = db.get('uploads', id)
      if (job) job.resumed = true
      return execute(job)
    },
    forgetUpload({ id }) {
      check(current?.id !== id, 'Stop the upload first.')
      const j = db.get('uploads', id)
      check(j && /^[A-F0-9-]{36}$/i.test(j.id), 'Unknown upload.')
      fs.rmSync(p.join(root, 'Upload-' + j.id + '.bin'), { force: true })
      db.drop('uploads', id)
    },
    busy: () => !!current,
    cancel() {
      stopped = true
      stream?.destroy(Error('Paused. Original kept.'))
    },
  }
}
module.exports = uploads
