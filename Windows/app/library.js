const library = (() => {
  function origin(data = '') {
    // Zone.Identifier stays untouched. Only the host survives this function.
    for (const key of ['HostUrl', 'ReferrerUrl']) {
      const text = data.match(new RegExp('^' + key + '=(.+)$', 'mi'))?.[1]
      if (!text) continue
      try {
        const url = new URL(text.trim())
        if (!/^https?:$/.test(url.protocol)) continue
        const host = url.hostname.toLowerCase().replace(/^www\./, '')
        if (/(^|\.)whatsapp\.(com|net)$/.test(host)) return 'whatsapp'
        if (host) return host
      } catch {}
    }
    return 'unknown'
  }
  function parse(input, now = new Date()) {
    const filters = {}
    const text = input
      .toLowerCase()
      .replace(/[’]/g, "'")
      .replace(/\b(?:last week(?:'s)?|pichle hafte(?: ke)?)\b/g, () => {
        const d = new Date(now.getFullYear(), now.getMonth(), now.getDate() - ((now.getDay() + 6) % 7))
        filters.before = +d
        d.setDate(d.getDate() - 7)
        filters.after = +d
        return ' '
      })
      .replace(/\b(?:from\s+|source:)([a-z0-9.-]+)/g, (_, x) => {
        filters.source = x
        return ' '
      })
      .replace(/\b(?:pdfs?|images?|videos?|documents?|audio|archives?)\b/g, (x) => {
        filters.kind = x.replace(/s$/, '')
        return ' '
      })
      .replace(/\b(before|after):(\d{4}-\d\d-\d\d)\b/g, (all, k, d) => {
        const time = Date.parse(d + 'T00:00:00')
        if (!Number.isFinite(time)) return all
        filters[k] = time
        return ' '
      })
      .trim()
      .split(/\s+/)
      .filter(Boolean)
    return { ...filters, text }
  }
  function match(x, q) {
    if (q.source && (x.origin || 'unknown') !== q.source) return false
    if ((q.after != null && x.modified < q.after) || (q.before != null && x.modified >= q.before))
      return false
    if (q.kind && (q.kind === 'pdf' ? x.ext !== 'pdf' : x.kind.toLowerCase().replace(/s$/, '') !== q.kind))
      return false
    return q.text.every((s) =>
      /^[<>]\d+(\.\d+)?$/.test(s)
        ? s[0] === '>'
          ? x.size > Number(s.slice(1)) * 1e6
          : x.size < Number(s.slice(1)) * 1e6
        : [x.name, x.kind, x.path, x.text, x.origin, new Date(x.modified).toLocaleDateString()]
            .join(' ')
            .toLowerCase()
            .includes(s)
    )
  }
  function compare(previous, items) {
    const current = new Map(items.map((x) => [x.path, x.identity]))
    const changes = { added: [], changed: [], missing: [] }
    if (previous) {
      const old = new Map(previous)
      for (const [path, id] of current)
        if (old.get(path) !== id) (old.has(path) ? changes.changed : changes.added).push(path)
      for (const path of old.keys()) if (!current.has(path)) changes.missing.push(path)
    }
    return { changes, current: [...current] }
  }
  return { origin, parse, match, compare }
})()
if (typeof module !== 'undefined') module.exports = library
