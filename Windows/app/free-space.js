// Keep small, bounded series. Day boundaries use the PC's local calendar.
function since(time, days) {
  const d = new Date(time)
  return +new Date(d.getFullYear(), d.getMonth(), d.getDate() - days + 1)
}
function sample(db, id, free, time = Date.now()) {
  if (!id || !Number.isFinite(free) || free < 0) return
  const data = db.get('freeSpace', id) || { id }
  function record(key, slot, cutoff) {
    const values = (data[key] || []).filter((x) => x.time >= cutoff && x.time <= time)
    const prev = values.at(-1)
    const row = { time, slot, free, low: free, high: free }
    if (prev?.slot === slot) {
      values.pop()
      row.low = Math.min(prev.low, free)
      row.high = Math.max(prev.high, free)
    }
    data[key] = values.concat(row)
  }
  record('minutes', Math.floor(time / 60000), time - 3600000)
  record('hours', Math.floor(time / 60000) - new Date(time).getMinutes(), since(time, 7))
  record('days', since(time, 1), since(time, 30))
  db.put('freeSpace', data)
}
function read(db, id, period, now = Date.now()) {
  const data = db.get('freeSpace', id) || {}
  const [key, start] = {
    '1 hr': ['minutes', now - 3600000],
    '24 hrs': ['hours', now - 86400000],
    '7 days': ['hours', since(now, 7)],
    '30 days': ['days', since(now, 30)],
  }[period]
  return { start, end: now, rows: (data[key] || []).filter((x) => x.time >= start && x.time <= now) }
}
module.exports = { sample, read }
