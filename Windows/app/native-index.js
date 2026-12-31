// A derived index for the current route only. File operations still re-read the
// individual journal record and the broker checks the Windows file identity.
const { check } = require('./files')
const { usage } = require('./native-cache')
const { hash } = require('node:crypto')
const fold = (name) => name.normalize('NFC').toUpperCase()
function nativeIndex(key, rows) {
  const files = new Map(),
    names = new Map(),
    paths = new Set(),
    remote = new Map(),
    dirty = new Set()
  const totals = usage([], []),
    origins = new Map()
  let ordered
  function adjust(x, sign) {
    const bytes = usage([x], [])
    for (const k of ['clean', 'dirty', 'pinned']) totals[k] += bytes[k] * sign
    const count = (remote.get(x.path) || 0) + sign
    if (count) remote.set(x.path, count)
    else remote.delete(x.path)
    const origin = hash('sha256', JSON.stringify([x.origin || x.path, x.originVersion || x.version]))
    const frequency = (origins.get(origin) || 0) + sign
    if (frequency) origins.set(origin, frequency)
    else origins.delete(origin)
    const name = fold(x.name)
    if (sign === 1) {
      names.set(name, x.id)
      paths.add(origin)
      if (!x.clean && !x.missing && !x.creating && x.fileId && x.seen) dirty.add(x.id)
    } else {
      if (names.get(name) === x.id) names.delete(name)
      if (!frequency) paths.delete(origin)
      dirty.delete(x.id)
    }
  }
  function update(id, x) {
    const old = files.get(id)
    if (old) adjust(old, -1)
    if (x && x.route === key && !x.pendingAlias) {
      if (!old) ordered = null
      files.set(id, x)
      adjust(x, 1)
    } else if (old) {
      files.delete(id)
      ordered = null
    }
  }
  for (const row of rows) {
    const x = JSON.parse(row.data)
    update(x.id, x)
  }
  function page(offset = 0, requested = []) {
    check(Number.isSafeInteger(offset) && offset >= 0 && Array.isArray(requested) && requested.length <= 500)
    ordered ??= [...files.keys()]
    offset = Math.min(Math.floor(offset / 75) * 75, Math.floor(Math.max(0, files.size - 1) / 75) * 75)
    return {
      offset,
      count: files.size,
      files: ordered.slice(offset, offset + 75).map((id) => files.get(id)),
      mapped: requested.filter((path) => remote.has(path)),
    }
  }
  return { key, files, names, paths, totals, dirty, update, page }
}
module.exports = { nativeIndex, fold }
