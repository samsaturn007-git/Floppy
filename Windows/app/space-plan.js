// Used by the cleaner and the individual file review. Suggestions never start transfers.
const spacePlan = (() => {
  function local(file, locations, accounts) {
    const path = file.path.toLowerCase().replaceAll('/', '\\')
    if (
      file.linked ||
      file.blocked ||
      file.pinned ||
      file.keeper ||
      file.project ||
      /(?:^|\\)(?:\.ssh|\.gnupg|\.aws|\.azure|\.docker|wsl|virtual machines|virtualbox vms|\.venv|outlook files|system volume information|recovery|boot|\.floppy[^\\]*)(?:\\|$)|\.(?:exe|dll|msi|msix|com|ps1|bat|cmd|vhdx?|vmdk|ova|pst|ost|floppykit|key|pem|lnk|url|reg|js|jse|vbs|vbe|wsf|wsh|hta|cpl|pif|jar|appx|appxbundle|msixbundle|msp|psm1|psd1|scf|chm|scr|pfx|kdbx)$/.test(
        path
      ) ||
      /[:]/.test(path.slice(2)) ||
      path.startsWith('\\\\') ||
      /(?:^|\\)(?:onedrive(?: - [^\\]*)?|dropbox|pcloud(?: drive| sync)?|drime(?: drive| sync)?|google drive|icloud drive|appdata|windows|program files(?: \(x86\))?|programdata|node_modules|\$recycle\.bin|\.git|cache|caches|temp)(?:\\|$)/.test(
        path
      )
    )
      return false
    return ![
      ...locations.filter((x) => ['Sync', 'Vault'].includes(x.type)),
      ...accounts.filter((x) => x.path),
    ].some((x) => path.startsWith(x.path.toLowerCase().replaceAll('/', '\\').replace(/\\$/, '') + '\\'))
  }
  function candidate(items, locations, accounts, now = Date.now()) {
    let best
    for (const x of items) {
      if (
        x.size >= 100e6 &&
        x.allocationKnown !== false &&
        x.allocated > (best?.allocated || 0) &&
        ['Images', 'Video', 'Audio', 'Archives'].includes(x.kind) &&
        now - Math.max(x.modified, x.access) >= 90 * 864e5 &&
        local(x, locations, accounts)
      )
        best = x
    }
    return best
  }
  const reserve = (size) => Math.max(1e9, Math.floor(size / 10))
  function rank(accounts, size, report, now = Date.now(), largest = size, items = [], history = []) {
    const selected = new Map(items.filter((x) => x.identity).map((x) => [x.identity, x]))
    const rows = accounts
      .filter((x) => !x.direct && !x.path && x.provider !== 'Local folder')
      .map((account) => {
        const q = report?.space?.[account.id]
        const queued = report?.reserved?.[account.id] ?? 0
        const policy = !account.recoveryOnly && account.detected !== 'Work' && account.owner === 'Personal'
        const fresh = Number.isSafeInteger(q?.checked) && q.checked <= now && now - q.checked <= 60000
        const free =
          !report?.unavailable &&
          !report?.pending &&
          !report?.uploading &&
          !report?.retrying &&
          fresh &&
          !report?.issues?.[account.id] &&
          !report?.denied?.[account.id] &&
          !report?.stale?.[account.id] &&
          !q?.stale &&
          Number.isSafeInteger(q?.free) &&
          q.free >= 0 &&
          (q.total == null || (Number.isSafeInteger(q.total) && q.free <= q.total))
            ? q.free
            : null
        const verified =
          policy && account.grant
            ? history.filter(
                (j) =>
                  j.type === 'Verified upload' &&
                  j.account === account.id &&
                  j.grant === account.grant &&
                  (!account.subject || account.subject === j.subject) &&
                  j.hash &&
                  j.version &&
                  j.time <= now
              )
            : []
        const matches = new Map()
        for (const j of verified) {
          const x = selected.get(j.identity)
          if (
            x &&
            j.source === x.path &&
            j.size === x.size &&
            (!matches.has(j.identity) || matches.get(j.identity).time < j.time)
          )
            matches.set(j.identity, j)
        }
        const recent = verified.filter((j) => now - j.time < 864e5)
        const last = recent
          .filter((j) => !j.resumed && j.size >= 1e6 && j.elapsed > 0)
          .sort((a, b) => b.time - a.time)[0]
        const estimate = last ? Math.ceil((size * last.elapsed) / last.size) : null
        return {
          account,
          matches: [...matches.values()],
          recent: recent.length > 0,
          estimate,
          queued,
          policy,
          free,
          fits:
            policy &&
            Number.isSafeInteger(queued) &&
            queued >= 0 &&
            Number.isSafeInteger(size) &&
            size > 0 &&
            Number.isSafeInteger(largest) &&
            largest > 0 &&
            largest <= size &&
            (!account.maxFile || largest <= account.maxFile) &&
            free !== null &&
            free - queued - size >= reserve(size),
        }
      })
      .sort(
        (a, b) =>
          Number(b.fits) - Number(a.fits) ||
          Number(!!b.account.preferred) - Number(!!a.account.preferred) ||
          b.matches.length - a.matches.length ||
          Number(b.recent) - Number(a.recent) ||
          (a.estimate ?? Infinity) - (b.estimate ?? Infinity) ||
          (b.free ?? -1) - b.queued - ((a.free ?? -1) - a.queued) ||
          a.account.id.localeCompare(b.account.id)
      )
    const winner = rows[0]
    for (const row of rows.filter((r) => r.fits)) {
      const factors = [
        [!!row.account.preferred, 'Preferred', 'Another account is preferred'],
        [row.matches.length, 'Prior receipt · recheck required', 'Fewer matching receipts'],
        [row.recent, 'Verified in the last day', 'No verification in the last day'],
        [row.estimate !== null, 'Measured transfer time', 'No recent timing'],
      ]
      const reasons = factors.filter((x) => x[0]).map((x) => x[1])
      const ahead =
        row === winner
          ? null
          : !!winner.account.preferred !== !!row.account.preferred
            ? factors[0][2]
            : winner.matches.length !== row.matches.length
              ? factors[1][2]
              : winner.recent !== row.recent
                ? factors[2][2]
                : winner.estimate !== row.estimate
                  ? row.estimate === null
                    ? factors[3][2]
                    : 'Longer estimated transfer'
                  : winner.free - winner.queued !== row.free - row.queued
                    ? 'Less available after reservations'
                    : 'Tied · account ID decides'
      const space = rows.filter((x) => x.fits).every((x) => row.free - row.queued >= x.free - x.queued)
      row.reason = [...(ahead ? [ahead] : []), ...reasons, space ? 'Most room' : 'Fits with reserve']
        .slice(0, 2)
        .join(' · ')
    }
    return rows
  }
  function target(v) {
    return v.target ?? Math.min(v.total, 50e9, Math.max(15e9, Math.round(v.total / 10)))
  }
  function priority(volumes, id) {
    const short = (v) => Math.max(0, target(v) - v.free) / v.total
    return [...volumes].sort(
      (a, b) => Number(b.id === id) - Number(a.id === id) || short(b) - short(a) || a.id.localeCompare(b.id)
    )
  }
  function plan(volume, items, downloads = [], now = Date.now()) {
    const seen = new Set()
    const valid = (x) => {
      if (
        x.volume !== volume.id ||
        !x.identity ||
        seen.has(x.identity) ||
        x.allocationKnown === false ||
        !(x.allocated > 0)
      )
        return false
      seen.add(x.identity)
      return true
    }
    const clean = downloads
      .filter((x) => !x.dirty && !x.pinned && valid(x))
      .reduce((s, x) => s + x.allocated, 0)
    const files = items
      .filter((x) => candidate([x], [], [], now) && valid(x))
      .sort((a, b) => b.allocated - a.allocated)
    const pending = files.reduce((s, x) => s + x.allocated, 0)
    const upload = files.reduce((s, x) => s + x.size, 0)
    const intermediate = Math.min(volume.total, volume.free + clean)
    const maximum = Math.min(volume.total, intermediate + pending)
    return {
      files,
      clean,
      pending,
      upload,
      traffic: 2 * upload,
      intermediate,
      maximum,
      gap: Math.max(0, target(volume) - maximum),
    }
  }
  return { local, candidate, rank, reserve, plan, target, priority }
})()
if (typeof module !== 'undefined') module.exports = spacePlan
