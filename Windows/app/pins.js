// Call inside the same SQLite write transaction that reserves a stage.
// Local folder pins, completed remote pins and paused transfers share a budget.
const { check } = require('./files')
function reserve(db, size) {
  const jobs = db.list('transfers').filter((x) => x.pin)
  const snapshots = db.list('activity').filter((x) => x.type === 'Offline' && !x.removed)
  const total = [...snapshots, ...jobs, ...db.list('nativeFiles').filter((x) => x.pinned)].reduce(
    (n, x) => n + x.size,
    size
  )
  const budget = (db.get('settings', 'user')?.budget || 8) * 2 ** 30
  check(Number.isSafeInteger(total) && total >= 0 && total <= budget, 'Offline storage budget reached.')
}
module.exports = { reserve }
