const { DatabaseSync } = require('node:sqlite'),
  p = require('node:path'),
  fs = require('node:fs')
function state(root) {
  fs.mkdirSync(root, { recursive: true, mode: 0o700 })
  const db = new DatabaseSync(p.join(root, 'activity.db'))
  db.exec(
    'PRAGMA busy_timeout=5000; PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; CREATE TABLE IF NOT EXISTS records(kind TEXT,id TEXT,data TEXT,PRIMARY KEY(kind,id))'
  )
  const up = db.prepare('INSERT OR REPLACE INTO records VALUES(?,?,?)'),
    get = db.prepare('SELECT data FROM records WHERE kind=? AND id=?'),
    list = db.prepare('SELECT data FROM records WHERE kind=? ORDER BY rowid DESC')
  const views = new Map()
  let version
  const changes = db.prepare('PRAGMA data_version')
  return {
    native(key) {
      const v = changes.get().data_version
      if (version !== v) {
        views.clear()
        version = v
      }
      if (!views.has(key)) {
        const rows = db.prepare(
          "SELECT data FROM records WHERE kind='nativeFiles' AND json_extract(data,'$.route')=? ORDER BY rowid DESC"
        )
        views.set(key, require('./native-index').nativeIndex(key, rows.iterate(key)))
      }
      return views.get(key)
    },
    releaseNative: (key) => views.delete(key),
    atomic(fn) {
      db.exec('BEGIN IMMEDIATE')
      try {
        const result = fn()
        if (result?.then) throw Error('Transactions must be synchronous.')
        db.exec('COMMIT')
        return result
      } catch (e) {
        views.clear()
        db.exec('ROLLBACK')
        throw e
      }
    },
    put(kind, item) {
      const data = JSON.stringify(item)
      up.run(kind, item.id, data)
      if (kind === 'nativeFiles')
        for (const native of views.values())
          if (item.route === native.key || native.files.has(item.id)) native.update(item.id, JSON.parse(data))
      return item
    },
    get(kind, id) {
      const row = get.get(kind, id)
      if (row) return JSON.parse(row.data)
    },
    ids(kind) {
      return db
        .prepare('SELECT id FROM records WHERE kind=? ORDER BY rowid DESC')
        .all(kind)
        .map((x) => x.id)
    },
    list(kind) {
      return list.all(kind).map((x) => JSON.parse(x.data))
    },
    drop(kind, id) {
      db.prepare('DELETE FROM records WHERE kind=? AND id=?').run(kind, id)
      if (kind === 'nativeFiles') for (const native of views.values()) native.update(id)
    },
    close() {
      db.close()
    },
  }
}
module.exports = state
