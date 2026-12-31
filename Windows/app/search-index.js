// Local, opt-in OCR. The index is independent of scan history. Never attach
// saved text to a replacement file or a recycled drive letter.
const crypto = require('node:crypto')
const { check, reviewedFile, info, digest } = require('./files')
const scope = require('./scope'),
  native = require('./native'),
  library = require('./library')
function index(db, root) {
  const keyFor = (x) => crypto.hash('sha256', x.path)
  function verify(x) {
    scope.protect(x.path, db, root)
    check(x.identity && reviewedFile(x.path, x.identity) === x.identity)
    const volume = native.volume(x.path)
    check(volume, 'Disk identity unavailable.')
    return volume
  }
  function save(files, texts, origins, key) {
    check(files.length <= 500 && texts.length === files.length && origins.length === files.length)
    const rows = files.map((x, i) => {
      const volume = verify(x),
        id = keyFor(x)
      const iv = crypto.randomBytes(12),
        enc = crypto.createCipheriv('aes-256-gcm', key, iv)
      enc.setAAD(Buffer.from(JSON.stringify([id, x.identity, volume])))
      const body = Buffer.concat([
        iv,
        enc.update(JSON.stringify({ text: texts[i].slice(0, 16000), origin: origins[i] })),
        enc.final(),
        enc.getAuthTag(),
      ])
      return { id, volume, path: x.path, identity: x.identity, body: body.toString('base64') }
    })
    db.atomic(() => {
      const existing = new Map(db.list('ocr').map((x) => [x.id, x.body.length]))
      for (const row of rows) existing.set(row.id, row.body.length)
      check(
        existing.size <= 5000 && [...existing.values()].reduce((a, b) => a + b, 0) <= 48 * 1024 * 1024,
        'Clear saved search text before indexing more files.'
      )
      for (const row of rows) db.put('ocr', row)
    })
  }
  function read(row, key) {
    check(row.volume === verify(row) && row.id === keyFor(row))
    const bytes = Buffer.from(row.body, 'base64')
    const dec = crypto.createDecipheriv('aes-256-gcm', key, bytes.subarray(0, 12))
    dec.setAAD(Buffer.from(JSON.stringify([row.id, row.identity, row.volume])))
    dec.setAuthTag(bytes.subarray(-16))
    return JSON.parse(Buffer.concat([dec.update(bytes.subarray(12, -16)), dec.final()]))
  }
  function attach(items, key) {
    const map = new Map(items.map((x) => [x.path, x]))
    for (const row of db.list('ocr')) {
      const item = map.get(row.path)
      if (!item) continue
      if (item.identity !== row.identity) {
        db.drop('ocr', row.id)
        continue
      }
      try {
        Object.assign(item, read(row, key))
      } catch {}
    }
  }
  function search(query, key) {
    check(typeof query === 'string' && query.length <= 256)
    const q = library.parse(query),
      rows = [],
      all = db.list('ocr')
    let count = 0,
      unavailable = 0
    for (const row of all) {
      try {
        const labels = read(row, key),
          item = info(row.path)
        if (item.identity !== row.identity) {
          unavailable++
          continue
        }
        if (library.match({ ...item, ...labels }, q)) {
          count++
          if (rows.length < 100) rows.push({ ...item, origin: labels.origin })
        }
      } catch {
        unavailable++
      }
    }
    return { rows, count, unavailable, total: all.length }
  }
  function forget(path) {
    for (const row of db.list('ocr')) if (!path || scope.inside(row.path, path)) db.drop('ocr', row.id)
  }
  return { save, attach, search, forget }
}
function reconcile(db, root, items, progress) {
  const locks = db.list('keepers')
  if (!locks.length) return
  const candidates = new Map()
  for (const x of items) {
    if (candidates.has(x.identity)) candidates.set(x.identity, null)
    else candidates.set(x.identity, x)
  }
  for (const k of locks) {
    const x = candidates.get(k.identity)
    if (!x || x.linked) continue
    try {
      scope.protect(x.path, db, root)
      const volume = native.volume(x.path)
      if (!volume || (k.volume && volume !== k.volume) || (x.path !== k.path && !k.volume)) continue
      if (x.path === k.path && k.volume) continue
      reviewedFile(x.path, k.identity)
      if (digest(x.path, progress) !== k.hash) continue
      reviewedFile(x.path, k.identity)
      if (native.volume(x.path) !== volume) continue
      db.atomic(() => {
        const prior = db.get('keepers', k.id)
        if (prior?.path !== k.path || prior.identity !== k.identity) return
        db.put('keepers', { ...k, volume, path: x.path, previous: k.path, checked: Date.now() })
      })
    } catch {
      progress(0, 0, 'Checking keepers')
    }
  }
}
module.exports = { index, reconcile }

// Replacement is a separate reviewed action. A failed digest, swapped
// volume or competing review must leave the old keeper lock intact.
function lockKeeper(db, root, { path, identity, hash, replace }, progress) {
  scope.protect(path, db, root)
  const volume = native.volume(path)
  check(volume && identity && reviewedFile(path, identity) === identity, 'Recheck the keeper and its drive.')
  check(hash === digest(path, progress), 'The proposed keeper has different contents.')
  reviewedFile(path, identity)
  check(native.volume(path) === volume, 'Keeper volume changed.')
  db.atomic(() => {
    const prior = db.get('keepers', hash)
    check(
      replace
        ? prior &&
            prior.path === replace.path &&
            prior.identity === replace.identity &&
            prior.volume === replace.volume
        : !prior ||
            (prior.path === path &&
              prior.identity === identity &&
              (!prior.volume || prior.volume === volume)),
      'The previous keeper changed. Review again.'
    )
    db.put('keepers', { id: hash, path, identity, hash, volume, previous: prior?.path, checked: Date.now() })
  })
}
module.exports.lockKeeper = lockKeeper
