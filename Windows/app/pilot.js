// Only hypothetical seats. These records never authorize or deny a file operation.
const { check } = require('./files')
const offers = [
  { price: 19, seats: 2, mixed: false },
  { price: 29, seats: 3, mixed: true },
]
function preview(db, { choice, platform, replace, reset }, now = Date.now()) {
  let item = db.get('pilot', 'preview')
  if (reset) {
    db.drop('pilot', 'preview')
    return null
  }
  if (choice !== undefined) {
    check(offers[choice] && Number.isInteger(choice))
    item = { id: 'preview', choice, devices: [], until: now + 14 * 864e5, grace: now + 21 * 864e5 }
  }
  if (platform) {
    check(item && now < item.until, 'Preview expired. Local tools and recovery remain available.')
    const offer = offers[item.choice]
    check(platform === 'Windows' || (platform === 'Mac' && offer.mixed), 'Choose an eligible platform.')
    if (replace !== undefined) {
      check(Number.isInteger(replace) && replace >= 0 && replace < item.devices.length)
      item.devices.splice(replace, 1)
    }
    check(item.devices.length < offer.seats, 'Transfer an existing seat first.')
    item.devices.push(platform)
  }
  if (!item) return null
  if (platform || choice !== undefined) db.put('pilot', item)
  return { ...item, ...offers[item.choice], expired: now >= item.until }
}
module.exports = { preview }

// Counters are derived only on request from existing local receipts.
// No file/account identifiers or precise times leave this function.
function outcomes(db, { action = 'status', folder } = {}, now = Date.now(), root) {
  const day = 86400000
  if (action === 'stop') {
    db.drop('pilot', 'counts')
    return null
  }
  let consent = db.get('pilot', 'counts')
  if (action === 'start' && !consent) consent = db.put('pilot', { id: 'counts', start: now })
  if (!consent) return null
  const rows = db.list('activity').filter((j) => !j.pending && j.time >= consent.start && j.time <= now)
  const moves = rows.filter((j) => j.type === 'Recycle' && j.remote && j.upload && j.hash)
  const byId = new Map(rows.map((r) => [r.id, r]))
  const restores = new Set()
  for (const r of rows) {
    if (r.type !== 'Verified download' || !r.receipt) continue
    const source = byId.get(r.receipt)
    if (
      source &&
      source.time <= r.time &&
      r.account === source.account &&
      r.version === source.version &&
      source.remote === r.source &&
      source.hash === r.hash
    )
      restores.add(source.id)
  }
  const confirmed = (j) => j.reopened >= j.time && j.reopened <= now
  const active = rows.filter((j) =>
    ['Copy', 'Verified upload', 'Verified download', 'Studio', 'Restore', 'Organize', 'Offline'].includes(
      j.type
    )
  )
  const summary = {
    platform: 'Windows',
    eligibleTrials: 1,
    verifiedReopen: Number(moves.some(confirmed)),
    completedMoves: moves.length,
    reopenedMoves: moves.filter(confirmed).length,
    restoredMoves: moves.filter(
      (j) =>
        restores.has(j.id) ||
        restores.has(j.upload) ||
        (j.undone && j.restoredAt >= j.time && j.restoredAt <= now)
    ).length,
    weekFourRepeat:
      now < consent.start + 28 * day
        ? null
        : Number(
            active.some((x) => x.time < consent.start + 21 * day) &&
              active.some((x) => x.time >= consent.start + 21 * day && x.time < consent.start + 28 * day)
          ),
    purchases: null,
    refunds: null,
    supportContacts: null,
  }
  if (action !== 'export') return summary
  const p = require('node:path')
  const { staged, write, free } = require('./files')
  require('./scope').protect(folder, db, root)
  const data = Buffer.from(JSON.stringify(summary, null, 2) + '\n')
  return staged(
    free(p.join(folder, 'Floppy Windows trial counts.json')),
    (fd) => write(fd, data),
    require('node:crypto').hash('sha256', data)
  )
}
module.exports.outcomes = outcomes
