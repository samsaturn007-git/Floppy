// Each account has its own broker, callback queue, registered root and journal.
// Only the first transition pauses WinFsp. The last disconnect owns restoration.
const { check, uid } = require('./files')
const p = require('node:path')
const createRoot = require('./cloud-root')
module.exports = function nativeRoots(options) {
  const { db, notify, allocation = require('./native').allocation } = options
  let generation = 0
  const managers = new Map(),
    retries = new Map()
  const legacy = db.get('nativeRoute', 'current')
  if (legacy)
    db.atomic(() => {
      // A downgrade may have written a newer single-route record for this
      // exact folder. Never merge two identities on the strength of a label.
      const prior = legacy.account && db.get('nativeRoute', legacy.account)
      check(
        legacy.account &&
          legacy.account !== 'current' &&
          (!prior ||
            ['account', 'subject', 'key', 'grant', 'volume', 'rootID'].every((k) => prior[k] === legacy[k])),
        'Conflicting native route records. Keep the current profile.'
      )
      db.put('nativeRoute', { ...legacy, id: legacy.account })
      db.drop('nativeRoute', 'current')
    })
  const routes = () => db.list('nativeRoute').filter((x) => x.enabled)
  const enabled = (id) => (id === undefined ? routes().length > 0 : !!db.get('nativeRoute', id)?.enabled)
  function worker(id) {
    check(typeof id === 'string' && id.length > 0 && id !== 'current')
    if (!managers.has(id))
      managers.set(
        id,
        createRoot({
          ...options,
          routeId: id,
          cacheAllowance: () => {
            const rows = routes().filter((x) => x.manageCache)
            const limit = (db.get('settings', 'user')?.cache || 8) * 2 ** 30
            const others = rows
              .filter((r) => r.account !== id)
              .reduce((sum, r) => sum + db.native(r.key).totals.clean, 0)
            return Math.max(0, limit - others)
          },
        })
      )
    return managers.get(id)
  }
  function validate(id, grant) {
    const route = db.get('nativeRoute', id),
      account = db.get('accounts', id)
    check(
      route?.enabled &&
        route.account === id &&
        route.grant === grant &&
        account?.grant === grant &&
        account.subject === route.subject &&
        !account.recoveryOnly &&
        !account.direct,
      'Review the connected account again.'
    )
    return route
  }
  function page({ id, grant, offset, paths }) {
    validate(id, grant)
    return worker(id).status(offset, paths)
  }
  function destination(id, grant) {
    const r = validate(id, grant)
    const m = worker(id)
    check(m.connected() && r.rootID, 'Reconnect this Cloud Files folder before moving files.')
    return { key: r.key, rootID: r.rootID, folder: m.status().folder }
  }
  async function verifyShortcut(job) {
    const { account: id, grant, nativeFile: file, rootKey, upload, hash, cloudTarget } = job
    const route = destination(id, grant)
    check(rootKey === route.key, 'Cloud Files folder changed. Original kept.')
    const x = await action({ id, grant, op: 'verifyLink', file })
    check(
      x.receipt === upload &&
        x.hash === hash &&
        x.path === job.remote &&
        p.join(route.folder, x.name) === cloudTarget,
      'Shortcut target changed. Original kept.'
    )
  }
  const eligible = (x) =>
    x &&
    x.clean &&
    x.fileId &&
    !x.missing &&
    !x.pinned &&
    !x.creating &&
    !x.pendingAlias &&
    x.size > 0 &&
    x.bytes >= x.size &&
    !db.get('nativeEdits', x.id)
  // The CFAPI byte count identifies a complete copy. Only measured local
  // allocation counts toward a space target, and each review is bounded.
  function downloads(volume) {
    const rows = []
    for (const r of routes()) {
      if (r.volume !== volume || !managers.get(r.id)?.connected()) continue
      const account = db.get('accounts', r.account)
      if (!account || account.recoveryOnly || account.grant !== r.grant || account.subject !== r.subject)
        continue
      const folder = destination(r.account, r.grant).folder
      for (const x of db.native(r.key).files.values()) {
        if (!eligible(x)) continue
        const allocated = allocation(p.join(folder, x.name), {})
        if (!Number.isSafeInteger(allocated) || allocated <= 0) continue
        rows.push({
          account: r.account,
          grant: r.grant,
          route: r.key,
          file: x.id,
          version: x.version,
          fileId: x.fileId,
          volume,
          allocated,
          allocationKnown: true,
          identity: 'native:' + volume + ':' + x.fileId,
          name: x.name,
        })
        if (rows.length === 100) return rows
      }
    }
    return rows
  }
  async function release({ id, grant, entries }) {
    const stamp = generation
    const route = destination(id, grant)
    check(Array.isArray(entries) && entries.length > 0 && entries.length <= 100)
    for (const row of entries) {
      const x = db.get('nativeFiles', row.file)
      check(
        stamp === generation &&
          row.account === id &&
          row.grant === grant &&
          row.route === route.key &&
          eligible(x) &&
          x.route === route.key &&
          x.fileId === row.fileId &&
          x.version === row.version &&
          x.name === row.name,
        'The download changed. Review available space again.'
      )
      const result = await action({ id, grant, op: 'release', file: x.id })
      db.put('activity', {
        id: uid(),
        type: 'Cloud Files cache release',
        time: Date.now(),
        account: id,
        source: x.name,
        size: Math.max(0, x.bytes - result.bytes),
      })
    }
    notify()
  }
  function summaries() {
    return routes().map((r) => {
      const retry = retries.get(r.id)
      return {
        account: r.account,
        enabled: true,
        connected: !!managers.get(r.id)?.connected(),
        retryAt: retry?.until,
        issue: retry?.error,
      }
    })
  }
  function failure(id, error) {
    const tries = 1 + (retries.get(id)?.tries || 0)
    retries.set(id, {
      tries,
      until: Date.now() + Math.min(300000, 5000 * 2 ** (tries - 1)),
      error: error.message,
    })
    if (tries === 1)
      notify({ error: (db.get('accounts', id)?.name || 'Cloud Files') + ' · ' + error.message })
  }
  let transition = false,
    pinning = false
  async function action(args) {
    const { id, grant, op } = args
    const switching = ['enable', 'rollback'].includes(op)
    if (switching) check(!transition, 'Another drive is switching.')
    if (op === 'pin') check(!pinning, 'Finish the current pin verification.')
    if (op !== 'enable') validate(id, grant)
    else check(db.get('accounts', id)?.grant === grant && !enabled(id), 'Review this account again.')
    const others = routes()
    const restore = others.length ? others.some((r) => r.resumeWinFsp) : !!args.resumeWinFsp
    if (switching) transition = true
    if (op === 'pin') pinning = true
    try {
      const result = await worker(id).action({ ...args, resumeWinFsp: restore })
      retries.delete(id)
      if (op === 'rollback') {
        managers.delete(id)
        db.releaseNative?.(db.get('nativeRoute', id).key)
        return { ...result, restoreWinFsp: restore && !enabled() }
      }
      return result
    } finally {
      if (switching) transition = false
      if (op === 'pin') pinning = false
    }
  }
  async function service(r) {
    const id = r.account
    if ((retries.get(id)?.until || 0) > Date.now()) return
    try {
      validate(id, r.grant)
      const root = worker(id)
      if (root.busy()) return
      if (!root.connected()) await root.action({ op: 'refresh', id, grant: r.grant })
      else await root.track()
      retries.delete(id)
    } catch (e) {
      failure(id, e)
    }
  }
  return {
    enabled,
    destination,
    downloads,
    release,
    verifyShortcut,
    action,
    page,
    summaries,
    status: () => {
      const items = summaries()
      return items.length ? { ...items[0], countRoots: items.length } : null
    },
    track: (busy = () => false) =>
      Promise.all(
        routes()
          .filter((r) => !busy(r.account))
          .map(service)
      ),
    busy: (id) =>
      id === undefined
        ? transition || [...managers.values()].some((m) => m.busy())
        : !!managers.get(id)?.busy(),
    cancel() {
      generation++
      for (const m of managers.values()) m.cancel()
    },
    async close() {
      const results = await Promise.allSettled([...managers.values()].map((m) => m.close()))
      const failed = results.find((x) => x.status === 'rejected')
      if (failed) throw failed.reason
    },
  }
}
