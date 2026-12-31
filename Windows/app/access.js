// Direct helpers own a single account. A configuration change or a mount
// transition is exclusive. One clean pause can serve several independent jobs.
const { check } = require('./files')
function access({ db, drive, notify }) {
  const lanes = new Map(),
    pages = new Map()
  let exclusive = Promise.resolve(),
    transition = Promise.resolve(),
    generation = 0,
    queued = 0,
    barriers = 0,
    unsettled = 0,
    paused
  function switchDrive(task) {
    const next = transition.then(task)
    transition = next.catch(() => {})
    return next
  }
  function withDrive(task, options = {}) {
    const { id, page } = options
    if (!page || !id) {
      pages.clear()
      return enqueue(task, options)
    }
    const account = db.get('accounts', id)
    check(
      account && typeof page.dir === 'string' && (page.cursor == null || typeof page.cursor === 'string'),
      'Review this folder again.'
    )
    const key = JSON.stringify([generation, id, account.grant, account.subject, page.dir, page.cursor])
    if (pages.has(key)) return pages.get(key)
    const result = enqueue(task, options).finally(() => {
      if (pages.get(key) === result) pages.delete(key)
    })
    pages.set(key, result)
    return result
  }
  function enqueue(task, { restore = true, id, exclusive: single = false } = {}) {
    const stamp = generation,
      account = id && db.get('accounts', id)
    check(queued < 32, 'Too many queued operations.')
    const shared = drive.independent && id && !single
    const key = shared ? id : ''
    const wait = shared
      ? Promise.all([exclusive, lanes.get(key)])
      : Promise.all([exclusive, ...lanes.values()])
    const confirm = () => {
      check(stamp === generation, 'Operation stopped.')
      if (id)
        check(account && account.grant === db.get('accounts', id)?.grant, 'Account changed. Review again.')
    }
    queued++
    if (!shared) barriers++
    unsettled++
    const work = wait
      .then(async () => {
        try {
          await switchDrive(async () => {
            confirm()
            if (!paused) {
              const letter = drive.mountedLetter()
              if (letter) {
                await drive.eject()
                const status = drive.status()
                check(
                  !drive.mounted() && !status.unavailable && !status.pending,
                  'Pending saves. Finish them before continuing.'
                )
              }
              paused = restore && letter
            }
          })
          confirm()
          return await task(!!paused)
        } finally {
          await switchDrive(async () => {
            // Include jobs waiting in this account's lane, even if the
            // last one is cancelled or its grant expires before it starts.
            if (--unsettled > 0) return
            const letter = paused
            paused = null
            if (
              letter &&
              !drive.mounted() &&
              !db.list('nativeRoute').some((r) => r.enabled) &&
              db.list('accounts').some((a) => !a.direct && !a.recoveryOnly)
            ) {
              try {
                await drive.connect(letter[0])
              } catch {
                notify({ error: 'Drive could not reconnect. Check Cloud Drive and Activity.' })
              }
            }
          })
        }
      })
      .finally(() => {
        queued--
        if (!shared) barriers--
        if (lanes.get(key) === tail) lanes.delete(key)
      })
    const tail = work.catch(() => {})
    if (shared) lanes.set(key, tail)
    else exclusive = tail
    return work
  }
  return {
    withDrive,
    busy: (id) => (id === undefined ? queued > 0 : barriers > 0 || lanes.has(id)),
    cancel: () => {
      generation++
      pages.clear()
    },
  }
}
module.exports = access
