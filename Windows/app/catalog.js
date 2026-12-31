// Explicit, expiring, nonrecursive snapshots. A search hit is never evidence
// that an object still exists and never authorizes a write or download.
const { check, safe, uid } = require('./files')
const lifetime = 7 * 86400000
function catalog(db, read, now = Date.now) {
  let epoch = 0
  const pending = new Map()
  function purge(id) {
    epoch++
    for (const row of db.list('catalog')) if (!id || row.account === id) db.drop('catalog', row.id)
  }
  function valid(denied = {}) {
    return db.list('catalog').filter((s) => {
      const account = db.get('accounts', s.account)
      if (
        !account?.grant ||
        s.grant !== account.grant ||
        account.recoveryOnly ||
        denied[s.account] ||
        s.time > now() ||
        now() - s.time >= lifetime
      ) {
        db.drop('catalog', s.id)
        return false
      }
      return true
    })
  }
  function list({ id, dir = '' }) {
    const grant = db.get('accounts', id)?.grant
    const key = JSON.stringify([id, grant, dir, epoch])
    if (!pending.has(key)) {
      const task = Promise.resolve()
        .then(() => read(id, dir))
        .then((rows) => {
          check(
            Array.isArray(rows) &&
              rows.every((r) => typeof r?.Name === 'string') &&
              db.get('accounts', id)?.grant === grant,
            'Folder or account changed.'
          )
          return rows
        })
        .catch((e) => {
          purge(id)
          throw e
        })
        .finally(() => pending.delete(key))
      pending.set(key, task)
    }
    return pending.get(key)
  }
  async function index({ id, grant, dir = '' }) {
    const account = db.get('accounts', id)
    check(
      grant && grant === account?.grant && !account.path && !account.recoveryOnly,
      'Choose a connected cloud account.'
    )
    if (dir) dir.split('/').forEach(safe)
    const start = epoch
    const rows = await list({ id, dir })
    check(
      start === epoch && !db.get('accounts', id)?.recoveryOnly,
      'Access changed. Review the folder again.'
    )
    const names = [...new Set(rows.map((r) => r.Name))]
    check(
      names.length <= 10000 && Buffer.byteLength(JSON.stringify(names)) <= 2 * 1024 * 1024,
      'Choose a smaller folder. No partial index was saved.'
    )
    const saved = valid()
    const old = saved.find((s) => s.account === id && s.dir === dir)
    check(
      (old || saved.length < 50) &&
        saved.reduce((n, s) => n + (s === old ? 0 : s.names.length), names.length) <= 50000,
      'Remove a saved folder first. Limit 50 folders and 50,000 names.'
    )
    db.put('catalog', { id: old?.id || uid(), account: id, grant, dir, time: now(), names })
    return names.length
  }
  function search({ query = '', id, offset = 0 }, denied) {
    check(typeof query === 'string' && query.length <= 256 && Number.isSafeInteger(offset) && offset >= 0)
    const folders = valid(denied)
    const text = query.trim().normalize('NFC').toLowerCase()
    let count = 0
    const results = []
    if (text)
      for (const f of folders) {
        if (id && f.account !== id) continue
        for (const name of f.names)
          if (name.normalize('NFC').toLowerCase().includes(text)) {
            if (count >= offset && results.length < 60) results.push({ folder: f.id, name })
            count++
          }
      }
    return {
      folders: folders.map(({ id, account, dir, time, names }) => ({
        id,
        account,
        dir,
        time,
        count: names.length,
      })),
      count,
      results,
    }
  }
  return {
    expire: () => valid(),
    purge,
    index,
    search,
    list,
    forget({ id }) {
      epoch++
      check(typeof id === 'string')
      db.drop('catalog', id)
    },
  }
}
module.exports = catalog
