const { DatabaseSync } = require('node:sqlite'),
  p = require('node:path'),
  fs = require('node:fs')
function state(root) {
  fs.mkdirSync(root, { recursive: true, mode: 0o700 })
  const db = new DatabaseSync(p.join(root, 'activity.db'))
  db.exec(
    'PRAGMA busy_timeout=5000; PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS records(kind TEXT,id TEXT,data TEXT,PRIMARY KEY(kind,id))'
  )
  const up = db.prepare('INSERT OR REPLACE INTO records VALUES(?,?,?)'),
    get = db.prepare('SELECT data FROM records WHERE kind=? AND id=?'),
    list = db.prepare('SELECT data FROM records WHERE kind=? ORDER BY rowid DESC')
  return {
    put(kind, item) {
      up.run(kind, item.id, JSON.stringify(item))
      return item
    },
    get(kind, id) {
      const row = get.get(kind, id)
      if (row) return JSON.parse(row.data)
    },
    list(kind) {
      return list.all(kind).map((x) => JSON.parse(x.data))
    },
    drop(kind, id) {
      db.prepare('DELETE FROM records WHERE kind=? AND id=?').run(kind, id)
    },
    close() {
      db.close()
    },
  }
}
module.exports = state
