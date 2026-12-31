const p = require('path'),
  fs = require('fs')
const { check, uid, ordinary, free, safe } = require('./files')
const native = require('./native'),
  space = require('./space-plan'),
  scope = require('./scope')
const batches = require('./batches')
const win = process.platform === 'win32'

function storage({ db, root, drive, ps, run, settings, notify, test, shell, access }) {
  const routes = require('./routes')({ db, root, drive, run, settings, shell })
  const reviews = new Map()
  let reconnect = false
  let generation = 0,
    placing = false,
    connecting = false,
    next = 0,
    failures = 0,
    network = true
  async function volumes() {
    const list = win ? JSON.parse(await ps('volumes')) : []
    if (!win && test) {
      const path = p.join(test, 'Disk'),
        s = fs.statfsSync(path)
      list.push({ path, label: 'Sample disk', free: s.bavail * s.bsize, total: s.blocks * s.bsize })
    }
    const seen = new Set(),
      out = []
    for (const v of list) {
      const id = native.volume(v.path)
      if (!id || seen.has(id) || drive.mountedLetter() === v.path.slice(0, 2)) continue
      seen.add(id)
      const old = db.get('volumes', id)
      const history = old?.history || []
      if (!history.length || Date.now() - history.at(-1).time > 3600000)
        history.push({ time: Date.now(), free: v.free })
      const disk = {
        ...v,
        id,
        name: win ? v.path.slice(0, 2) : 'Local',
        target: old?.target,
        alerts: old?.alerts,
        quietUntil: old?.quietUntil,
        lowSince:
          v.free < space.target({ ...v, target: old?.target }) && Date.now() - old?.seen <= 120000
            ? old.lowSince
            : null,
        history: history.slice(-168),
        seen: Date.now(),
      }
      db.put('volumes', disk)
      out.push(disk)
    }
    return space.priority(out, settings().pinnedDisk)
  }
  function target({ id, value }) {
    const v = db.get('volumes', id)
    check(v && Number.isSafeInteger(value) && value > 0 && value <= v.total, 'Choose a valid target.')
    db.put('volumes', { ...v, target: value })
  }
  function owner({ id, value, preferred, maxFile = 0, label }) {
    const account = db.get('accounts', id)
    check(
      account &&
        !account.direct &&
        !account.path &&
        ['Unassigned', 'Personal', 'Work', 'Blocked'].includes(value)
    )
    check(!placing, 'A plan is in progress.')
    check(value !== 'Personal' || account.detected !== 'Work', 'This provider identifies a managed account.')
    check(Number.isSafeInteger(maxFile) && maxFile >= 0, 'Choose a valid per-file ceiling.')
    const display = label?.trim() || account.name
    check(
      display.length <= 80 &&
        !db
          .list('accounts')
          .some(
            (a) => a.id !== id && [a.name, a.label].some((x) => x?.toLowerCase() === display.toLowerCase())
          ),
      'Choose a unique display name.'
    )
    reviews.clear()
    db.put('accounts', { ...account, label: display, maxFile, owner: value, preferred: !!preferred })
  }
  async function room({ id, items }) {
    const all = await volumes(),
      volume = all.find((v) => v.id === id)
    check(volume, 'Reconnect the selected disk.')
    const locations = db.list('locations'),
      accounts = db.list('accounts')
    const files = await run('placementFiles', {
      items: items.filter((x) => space.candidate([x], locations, accounts)),
    })
    const report = drive.status()
    const downloads =
      report.letter && !report.unavailable && native.volume(root) === id
        ? report.items
            .filter((x) => !x.dirty)
            .map((x) => {
              const allocated = native.allocation(x.path, fs.statSync(x.path))
              return { ...x, allocated, allocationKnown: allocated !== null, volume: id }
            })
        : []
    const nativeDownloads = drive.nativeRoot?.downloads?.(id) || []
    const result = space.plan(volume, files, [...downloads, ...nativeDownloads])
    const selected = []
    let gap = space.target(volume) - result.intermediate
    for (const f of result.files)
      if (gap > 0) {
        selected.push(f.identity)
        gap -= f.allocated
      }
    return {
      volume,
      all,
      downloads,
      nativeDownloads,
      selected,
      files: result.files,
      letter: report.letter,
      nativeRoots: report.nativeRoots || [],
    }
  }
  const validAccount = (id) => {
    const a = db.get('accounts', id)
    check(
      a && !a.path && !a.direct && !a.recoveryOnly && a.detected !== 'Work' && a.owner === 'Personal',
      'Choose an approved personal account.'
    )
    return a
  }
  async function networkCheck() {
    if (settings().metered) check((await ps('metered')) === 'no', 'Waiting for an unmetered connection.')
  }
  async function quota(id, size, largest, pausedLetter = null) {
    await networkCheck()
    const report = await drive.capacity({ id })
    const a = validAccount(id)
    check(
      (report.letter || null) === pausedLetter && space.rank([a], size, report, Date.now(), largest)[0]?.fits,
      'Space, permissions or queue changed. Check again after pending saves finish.'
    )
    return a
  }
  async function reviewPlan({ id, items, volume, move, folder, outputs, previous }) {
    if (previous) {
      const b = batches.remaining(db, previous)
      check(
        !move && id === b.id && folder === b.folder && volume === b.volume,
        'Review the original destination.'
      )
      items = items.map((file) => {
        const prior = b.items.find((x) => x.identity === file.identity && x.path === file.path)
        check(prior, 'The unstarted selection changed.')
        return prior
      })
    }
    check(
      !placing && !access?.busy() && items.length && items.length <= 100,
      'Review up to 100 files at a time.'
    )
    const disks = await volumes(),
      source = disks.find((v) => v.id === volume)
    check(source, 'Source disk missing.')
    const files = items.map((x) => {
      check(x.identity, 'Choose a current file from this scan.')
      return scope.placement(x, db, root)
    })
    check(
      files.every((x) => x.volume === volume) && new Set(files.map((x) => x.identity)).size === files.length
    )
    const size = files.reduce((s, x) => s + x.size, 0),
      letter = (settings().letter || 'F') + ':'
    const pause = folder ? null : drive.mountedLetter()
    check(!pause || pause === letter, 'Check the active drive letter.')
    let account, dest, folderId
    if (folder) {
      scope.protect(folder, db, root)
      dest = disks.find((v) => v.id === native.volume(folder))
      check(
        dest && dest.id !== volume && dest.free >= size + space.reserve(size),
        'Choose another local disk with enough available space.'
      )
      const s = fs.statSync(folder, { bigint: true })
      folderId = [s.dev, s.ino].join(':')
      if (previous) {
        const b = db.get('placements', previous)
        check(folderId === b.folderId && dest.id === b.dest, 'Reconnect the original destination.')
      }
    } else account = await quota(id, size, Math.max(...files.map((x) => x.size)), pause)
    const useNative = !!move && !!drive.nativeRoot?.enabled()
    const destination = useNative ? drive.nativeRoot.destination(id, account.grant) : null
    if (move)
      check(
        win && source.recycle && account && (destination || pause || !fs.existsSync(letter + '\\')),
        'Use copy only. A fixed NTFS volume, reliable recycling and free drive letter are required.'
      )
    const names = new Set()
    if (win)
      for (const [index, x] of files.entries()) {
        try {
          await ps('safeSource', { path: x.path, copyOnly: !move })
        } catch (e) {
          if (e.message.includes('File in use.')) return { locked: index }
          throw e
        }
      }
    if (outputs) check(Array.isArray(outputs) && outputs.length === files.length)
    for (const [index, file] of files.entries()) {
      file.key = uid()
      file.output = safe(outputs ? outputs[index] : file.name)
      check(
        p.extname(file.output).toLowerCase() === p.extname(file.name).toLowerCase(),
        'Keep the original file extension.'
      )
      file.to = folder ? free(p.join(folder, file.output)) : 'Floppy Archive/' + file.key + '/' + file.output
      check(!names.has(file.to.toLowerCase()), 'Review duplicate output names separately.')
      names.add(file.to.toLowerCase())
      if (destination) {
        check(
          require('./native-tree').supported(file.output),
          'Choose a supported Cloud Files format or copy only.'
        )
        const index = db.native(destination.key)
        const key = require('./native-index').fold(file.output)
        check(
          !index.names.has(key) && !names.has('native:' + key),
          'Rename the output. A placeholder already uses that name.'
        )
        names.add('native:' + key)
      }
      if (move) file.shortcut = free(file.path + '.lnk')
    }
    const token = uid()
    reviews.clear()
    const review = {
      token,
      previous,
      files,
      source,
      size,
      account,
      dest,
      folder,
      folderId,
      move,
      destination,
      letter,
      pause,
      mountId: pause ? drive.mountId() : null,
      until: Date.now() + 120000,
    }
    reviews.set(token, review)
    return review
  }
  async function place({ token }, recycle) {
    const j = reviews.get(token)
    reviews.delete(token)
    check(!placing && !access?.busy() && j && j.until > Date.now(), 'Review expired. Check space again.')
    if (j.previous) batches.remaining(db, j.previous)
    const approved = generation
    if (j.move) {
      const actual = drive.nativeRoot?.enabled()
        ? drive.nativeRoot.destination(j.account.id, j.account.grant)
        : null
      check(
        JSON.stringify(j.destination) === JSON.stringify(actual),
        'The drive changed. Review placement again.'
      )
    }
    const batch = batches.start(db, j)
    placing = true
    let remaining = j.size,
      paused = false
    try {
      if (j.pause) {
        check(
          drive.mountedLetter() === j.pause && drive.mountId() === j.mountId && !drive.active(),
          'Mount changed. Review again.'
        )
        check(validAccount(j.account.id).grant === j.account.grant, 'Account changed.')
        await drive.eject()
        paused = true
        check(
          !drive.mounted() && !drive.status().pending && !fs.existsSync(j.pause + '\\'),
          'Drive still in use or saves pending. Originals retained.'
        )
      }
      for (const [index, x] of j.files.entries()) {
        const ref = { batch: batch.id, entry: x.key }
        check(approved === generation, 'Stopped. Originals retained.')
        const file = scope.placement(x, db, root)
        check(file.volume === j.source.id && db.get('volumes', j.source.id)?.target === j.source.target)
        if (j.folder) {
          scope.protect(j.folder, db, root)
          const s = fs.statSync(ordinary(j.folder), { bigint: true })
          check(
            j.folderId === [s.dev, s.ino].join(':') &&
              native.volume(j.folder) === j.dest.id &&
              !fs.existsSync(x.to),
            'Destination changed.'
          )
          const disk = (await volumes()).find((v) => v.id === j.dest.id)
          check(
            disk && disk.free >= remaining + space.reserve(remaining),
            'Reconnect or free space on the selected disk.'
          )
          check(approved === generation, 'Stopped. Original kept.')
          scope.placement(x, db, root)
          if (win) await ps('safeSource', { path: x.path, copyOnly: true })
          check(approved === generation, 'Stopped. Original kept.')
          batches.mark(db, batch, index, 'started')
          await run('plannedCopy', { ...ref, file: x, folder: j.folder, folderId: j.folderId })
        } else {
          const a = await quota(j.account.id, remaining, x.size)
          check(a.grant === j.account.grant && a.name === j.account.name)
          if (win) await ps('safeSource', { path: x.path, copyOnly: !j.move })
          const receipt = await run('trashCheck', { path: x.path, reviewed: x.identity })
          check(approved === generation, 'Stopped. Original kept.')
          scope.placement(x, db, root)
          batches.mark(db, batch, index, 'started')
          const name = await drive.upload(
            { ...ref, id: a.id, path: x.path, planned: x.key, placement: true, output: x.output },
            receipt.hash
          )
          check(name === x.to, 'Destination changed. Original kept.')
          batches.mark(db, batch, index, 'copied')
          if (j.move) {
            let target = p.join(j.letter + '\\', a.name, name)
            check(approved === generation, 'Stopped. Original kept.')
            check(validAccount(a.id).grant === j.account.grant, 'Account authorization changed.')
            await ps('safeSource', { path: x.path })
            check(approved === generation, 'Stopped. Original kept.')
            scope.placement(x, db, root)
            check(
              !drive.mounted() &&
                !drive.status().pending &&
                (j.destination || !fs.existsSync(j.letter + '\\')) &&
                !fs.existsSync(x.shortcut) &&
                (settings().letter || 'F') + ':' === j.letter
            )
            const verified = db
              .list('activity')
              .find((job) => job.entry === x.key && job.batch === batch.id && job.type === 'Verified upload')
            check(
              verified &&
                verified.hash === receipt.hash &&
                verified.remote === name &&
                verified.grant === a.grant,
              'Missing verified receipt. Original kept.'
            )
            let mapping
            if (j.destination) {
              const route = drive.nativeRoot.destination(a.id, a.grant)
              check(
                route.key === j.destination.key && route.rootID === j.destination.rootID,
                'Cloud Files changed. Original kept.'
              )
              const mapped = await drive.nativeRoot.action({
                op: 'migrate',
                id: a.id,
                grant: a.grant,
                receipt: verified.id,
              })
              check(
                mapped.clean &&
                  mapped.hash === receipt.hash &&
                  mapped.name === x.output &&
                  approved === generation,
                'Mapping changed. Original kept.'
              )
              target = p.join(route.folder, mapped.name)
              mapping = { nativeFile: mapped.id, rootKey: route.key }
              scope.placement(x, db, root)
            }
            await recycle(x.path, receipt.hash, x.identity, null, {
              ...mapping,
              version: verified.version,
              upload: verified.id,
              ...ref,
              shortcut: x.shortcut,
              cloudTarget: target,
              account: a.id,
              grant: a.grant,
              remote: name,
            })
          }
        }
        if (j.folder) batches.mark(db, batch, index, 'copied')
        remaining -= x.size
      }
      db.put('placements', { ...batch, finished: Date.now() })
    } finally {
      if (paused) {
        reconnect = true
        try {
          check(network && (settings().letter || 'F') + ':' === j.pause)
          await networkCheck()
          await drive.connect()
        } catch {
          notify({
            error:
              'Could not remount the drive. Check saved copies in Activity and reconnect in Cloud Drive.',
          })
        }
      }
      placing = false
      const after = (await volumes().catch(() => [])).find((d) => d.id === j.source.id)
      if (after)
        db.put('care', {
          id: 'space-' + after.id,
          before: j.source.free,
          after: after.free,
          time: Date.now(),
        })
    }
  }
  async function connect() {
    check(!connecting && !placing, 'Finish the current transfer first.')
    connecting = true
    try {
      await networkCheck()
      await drive.connect()
      reconnect = true
      db.put('supervisor', { id: 'drive', wanted: !!settings().mount })
      failures = 0
      next = 0
    } finally {
      connecting = false
    }
  }
  async function eject() {
    check(!connecting && !placing, 'Finish the active operation before ejecting.')
    await drive.eject()
    reconnect = false
    db.put('supervisor', { id: 'drive', wanted: false })
  }
  let checking = false
  async function pulse() {
    if (
      !win ||
      access?.busy() ||
      checking ||
      connecting ||
      placing ||
      drive.active() ||
      !network ||
      Date.now() < next
    )
      return
    checking = true
    try {
      if (drive.mounted() && drive.status().unavailable)
        throw Error('Drive heartbeat missing. Preserve edits and check Activity.')
      const ready = recoveryBatch(db, access && drive.independent ? 4 : 1)
      if (ready.length) {
        await networkCheck()
        const results = await Promise.allSettled(
          ready.map(async (j) => {
            const resume = () => {
              const latest = db.get('uploads', j.id)
              if (
                !network ||
                !latest ||
                latest.updated !== j.updated ||
                !shouldRetry(latest, db.get('accounts', j.account))
              )
                return
              return drive.resumeUpload({ id: j.id })
            }
            if (access) return access.withDrive(resume, { id: j.account })
            if (!drive.mounted()) return resume()
          })
        )
        // Provider limits are persisted per job. Only a shared mount or
        // network failure should put the entire supervisor into backoff.
        const failed = results.find((x) => x.status === 'rejected')
        if (failed) notify({ error: failed.reason.message })
      } else if (
        !drive.mounted() &&
        !drive.nativeRoot?.enabled() &&
        (reconnect || (db.get('supervisor', 'drive')?.wanted ?? settings().mount)) &&
        db.list('accounts').some((x) => !x.direct && !x.recoveryOnly)
      ) {
        await connect()
        notify()
      }
      failures = 0
    } catch (e) {
      if (!failures) notify({ error: e.message })
      next = Date.now() + Math.min(300000, 5000 * 2 ** Math.min(6, failures++))
    } finally {
      checking = false
    }
  }
  function online(value) {
    network = value
    if (value) {
      if (drive.mounted()) drive.refresh()
      pulse()
    }
  }
  return {
    cancel: () => {
      reviews.clear()
      generation++
    },
    async route({ action, ...args }) {
      if (action === 'status') return routes.latest()
      check(
        !placing && !connecting && !access?.busy() && !drive.active(),
        'Finish outstanding drive work first.'
      )
      if (action === 'plan') return routes.plan(args)
      check(['apply', 'companion', 'reopen'].includes(action))
      const approved = generation
      connecting = true
      try {
        await networkCheck()
        return await routes[action](args, () => generation !== approved)
      } finally {
        connecting = false
      }
    },
    volumes,
    target,
    owner,
    room,
    reviewPlan,
    place,
    connect,
    eject,
    pulse,
    online,
    busy: () => placing || connecting,
  }
}
module.exports = storage

function shouldRetry(x, account, now = Date.now()) {
  if (!account || account.recoveryOnly || (x.grant && account.grant !== x.grant) || x.until > now)
    return false
  if (x.placement && (account.owner !== 'Personal' || account.detected === 'Work')) return false
  if (x.phase === 'Preparing') return !!(x.schema === 1 && x.identity && x.parent && x.grant && !x.sent)
  if (x.phase === 'Waiting') return true
  if (['Checking', 'Uploading'].includes(x.phase)) return !!x.sent
  return x.phase === 'Action needed' && !!x.reconcileAt && x.reconcileAt <= now && x.sent && !x.session
}
module.exports.shouldRetry = shouldRetry

function recoveryBatch(db, limit) {
  const selected = new Map()
  for (const j of db.list('uploads').sort((a, b) => (a.updated || 0) - (b.updated || 0))) {
    if (selected.has(j.account) || !shouldRetry(j, db.get('accounts', j.account))) continue
    selected.set(j.account, j)
    if (selected.size === limit) break
  }
  return [...selected.values()]
}
module.exports.recoveryBatch = recoveryBatch
