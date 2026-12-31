// Private, volatile read cache for a single connected root. No speculative
// reads. A range is usable only under the original account grant and revision.
const { check } = require('./files')
function rangeCache(maxBytes = 16 * 1024 * 1024, now = Date.now) {
  const chunks = new Map()
  let bytes = 0
  const remove = (k) => {
    const row = chunks.get(k)
    if (row) {
      bytes -= row.data.length
      chunks.delete(k)
    }
  }
  const key = (r, x) => JSON.stringify([r.key, r.account, r.grant, r.subject, x.id, x.version])
  function get(r, x, offset, length) {
    const prefix = key(r, x)
    const time = now()
    for (const [k, row] of chunks) {
      if (row.expires <= time) {
        remove(k)
        continue
      }
      const start = offset - row.offset
      if (row.prefix !== prefix || start < 0 || start + length > row.data.length) continue
      chunks.delete(k)
      chunks.set(k, row)
      return Buffer.from(row.data.subarray(start, start + length))
    }
  }
  function put(r, x, offset, data) {
    check(Buffer.isBuffer(data) && data.length > 0 && data.length <= 1048576)
    if (data.length > maxBytes) return
    const prefix = key(r, x),
      k = prefix + '|' + offset
    remove(k)
    while (bytes + data.length > maxBytes) remove(chunks.keys().next().value)
    chunks.set(k, { data: Buffer.from(data), prefix, offset, expires: now() + 15000 })
    bytes += data.length
  }
  return {
    get,
    put,
    clear: () => {
      chunks.clear()
      bytes = 0
    },
  }
}
function usage(files, edits) {
  const result = { clean: 0, pinned: 0, dirty: 0, staged: 0 }
  for (const f of files) {
    if (f.missing || f.pendingAlias) continue
    const n = Number.isSafeInteger(f.bytes) && f.bytes >= 0 ? f.bytes : 0
    result[!f.clean ? 'dirty' : f.pinned ? 'pinned' : 'clean'] += n
  }
  for (const x of edits) if (x.size > 0 && Number.isSafeInteger(x.size)) result.staged += x.size
  return result
}
function eviction(files, limit, now = Date.now()) {
  if (usage(files, []).clean <= limit) return
  return files
    .filter(
      (x) =>
        x.clean &&
        !x.pinned &&
        !x.pendingAlias &&
        !x.missing &&
        !x.creating &&
        x.size > 0 &&
        x.bytes >= x.size &&
        x.fileId &&
        (x.lastRead || x.seen) &&
        now - (x.lastRead || x.seen) > 60000 &&
        !(x.retryEviction > now)
    )
    .sort((a, b) => (a.lastRead || a.seen) - (b.lastRead || b.seen))[0]
}
module.exports = { rangeCache, usage, eviction }
