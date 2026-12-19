const fs = require('node:fs'),
  p = require('node:path'),
  { parentPort, workerData } = require('node:worker_threads')
const {
  uid,
  check,
  safe,
  ordinary,
  child,
  free,
  stamp,
  reviewedFile,
  digest,
  copy,
  move,
  info,
  scan,
} = require('./files')
const { Vault, send, receive } = require('./crypto')
const { root, stop } = workerData,
  db = require('./state')(root),
  vaults = new Map()
let last = 0
function progress(done, total, label) {
  if (Atomics.load(stop, 0)) throw Error('Stopped. Check Activity before trying again.')
  if (Date.now() - last > 140) {
    last = Date.now()
    parentPort.postMessage({ progress: { done, total, label } })
  }
}
const settings = () => db.get('settings', 'user') || {}
const save = (j) => db.put('activity', j)
const job = (type, source, target) =>
  save({
    id: uid(),
    type,
    source,
    target,
    identity: stamp(source),
    size: fs.statSync(source).size,
    time: Date.now(),
    pending: true,
    tmp: p.join(p.dirname(target), '.floppy-' + uid() + '.part'),
  })
function run(j) {
  if (j.type === 'Organize' || j.type === 'Undo') {
    j.hash = digest(j.source, progress)
    save(j)
    move(j.source, j.target, j.identity, j.hash)
  } else copy(j, progress, save)
  j.pending = false
  return save(j)
}
function fileCopy(source, folder, type = 'Copy', rel = p.basename(source)) {
  ordinary(source)
  check(!/\.floppykit$/i.test(source), 'Store recovery kits separately.')
  const target = free(child(folder, rel))
  return run(job(type, source, target))
}
function offline(file) {
  const list = db.list('activity').filter((x) => x.type === 'Offline' && !x.pending && !x.removed)
  if (
    list.some(
      (x) =>
        x.source === file &&
        x.identity === stamp(file) &&
        fs.existsSync(x.target) &&
        digest(x.target, progress) === x.hash
    )
  )
    return
  check(
    list.reduce((s, x) => s + x.size, 0) + fs.statSync(file).size <= (settings().budget || 8) * 2 ** 30,
    'Offline storage budget reached.'
  )
  const folder = p.join(root, 'Offline')
  fs.mkdirSync(folder, { recursive: true })
  const j = fileCopy(file, folder, 'Offline')
  fs.chmodSync(j.target, 0o444)
  return j
}
function snapshot(dir, options = {}) {
  return scan(dir, { progress, exclude: [root], ...options })
}
function organize(source, folder, name, base = p.dirname(source), identity) {
  localOrganizationPath(source)
  const before = reviewedFile(source, identity)
  const proposed = child(base, (folder ? folder + '/' : '') + safe(name))
  localOrganizationPath(p.dirname(proposed))
  check(proposed !== source, 'Choose a different name or folder.')
  const target = free(proposed)
  check(
    p.extname(source).toLowerCase() === p.extname(target).toLowerCase(),
    'Keep the original file extension.'
  )
  reviewedFile(source, before)
  return run(job('Organize', source, target))
}
function verified(j) {
  check(
    !j.pending && j.hash && digest(j.target, progress) === j.hash,
    'The verified copy has changed or is missing.'
  )
}
function vaultFor(path) {
  const vault = vaults.get(path)
  check(vault, 'Unlock the vault first.')
  return vault
}
function inspect(file) {
  const x = info(file)
  if (x.size < 8 * 1024 * 1024 && ['jpg', 'jpeg', 'png', 'webp', 'gif'].includes(x.ext))
    x.image = 'data:image/' + x.ext + ';base64,' + fs.readFileSync(file).toString('base64')
  if (
    [
      'json',
      'csv',
      'txt',
      'md',
      'log',
      'xml',
      'rtf',
      'ts',
      'py',
      'go',
      'js',
      'css',
      'html',
      'swift',
      'rs',
    ].includes(x.ext)
  ) {
    const fd = fs.openSync(file, 'r')
    try {
      x.text = require('./files').read(fd, Math.min(x.size, 65536)).toString()
    } finally {
      fs.closeSync(fd)
    }
  }
  return x
}
function matches(x, j) {
  return (
    (!j.kind || j.kind === 'All' || x.kind === j.kind) &&
    (!j.ext || x.ext === j.ext.toLowerCase()) &&
    (!j.contains || x.name.toLowerCase().includes(j.contains.toLowerCase())) &&
    (!j.min || x.size >= j.min * 1e6)
  )
}
function localOrganizationPath(path) {
  const file = fs.realpathSync.native(ordinary(path))
  const inDir = (dir) => {
    // Resolve both paths because Windows mixes short TEMP names and Explorer paths.
    const parent = fs.existsSync(dir) ? fs.realpathSync.native(dir) : dir
    const rel = p.relative(parent, file)
    return rel !== '..' && !rel.startsWith('..' + p.sep) && !p.isAbsolute(rel)
  }
  check(
    !file.startsWith('\\\\') &&
      !inDir(root) &&
      !/(?:^|[\\/])(onedrive(?: - [^\\/]*)?|dropbox|google drive|icloud drive)(?:[\\/]|$)/i.test(file) &&
      !db.list('locations').some((x) => x.type === 'Sync' && inDir(x.path)),
    'Choose local files outside synced folders and Floppy data.'
  )
}
const operations = {
  selection: ({ paths }) => {
    check(
      paths.length > 0 &&
        paths.every((path) => typeof path === 'string' && p.isAbsolute(path) && !path.startsWith('\\\\')),
      'Choose files in one local folder.'
    )
    const folder = p.dirname(paths[0])
    const seen = new Set()
    const files = paths.map((path) => {
      check(!p.relative(folder, p.dirname(path)), 'Choose files in one local folder.')
      check(
        !/^(\.floppy-|.*\.(floppykit|part|crdownload)$)/i.test(p.basename(path)),
        'Skip recovery kits and unfinished downloads.'
      )
      localOrganizationPath(path)
      const id = reviewedFile(path)
      check(!seen.has(id), 'Choose each file once.')
      seen.add(id)
      return info(path)
    })
    return { files, folder }
  },
  state() {
    const result = { settings: settings(), unlocked: [...vaults.keys()] }
    for (const k of [
      'activity',
      'locations',
      'jobs',
      'transfers',
      'layouts',
      'requests',
      'accounts',
      'grants',
    ])
      result[k] = db.list(k)
    // Deleted vault paths exist only while the corresponding vault is open.
    result.vaultDeleted = [...vaults].flatMap(([path, v]) =>
      v.items
        .filter((x) => x.deleted)
        .map((x) => ({
          type: 'Vault',
          id: x.id,
          source: x.path,
          vaultPath: path,
          size: x.size,
          time: (x.deleted + 978307200) * 1000,
        }))
    )
    return result
  },
  settings: (x) => db.put('settings', { ...settings(), ...x, id: 'user' }),
  scan: ({ path, drive }) => snapshot(path, { includeSync: drive }),
  disk: ({ path }) => snapshot(path, { disk: true }),
  drill: ({ path }) => {
    ordinary(path)
    const items = []
    for (const name of fs.readdirSync(path)) {
      try {
        progress(0, 0, 'Measuring')
        const file = p.join(path, name),
          s = fs.lstatSync(file)
        if (s.isDirectory()) {
          const { total } = snapshot(file)
          items.push({ path: file, name, folder: true, size: total })
        } else if (s.isFile()) items.push(info(file))
      } catch (e) {
        if (Atomics.load(stop, 0)) throw e
      }
    }
    return items.sort((a, b) => b.size - a.size)
  },
  inspect: ({ path }) => inspect(path),
  files: ({ paths }) =>
    paths.flatMap((path) =>
      fs.lstatSync(path).isDirectory() ? snapshot(path).items : [info(ordinary(path))]
    ),
  duplicates: ({ files }) => {
    const unique = new Set()
    const eligible = files.filter((x) => {
      if (!x.size || x.linked || !x.identity || unique.has(x.identity)) return false
      unique.add(x.identity)
      return true
    })
    const sizes = Map.groupBy(eligible, (x) => x.size),
      hashes = new Map()
    for (const group of sizes.values())
      if (group.length > 1)
        for (const x of group) {
          const stat = fs.lstatSync(x.path, { bigint: true })
          if (!stat.isFile() || stat.nlink !== 1n || stamp(x.path, stat) !== x.identity) continue
          const hash = digest(x.path, progress)
          if (stamp(x.path) !== x.identity) continue
          if (!hashes.has(hash)) hashes.set(hash, [])
          hashes.get(hash).push({ ...x, hash })
        }
    return [...hashes.values()].filter((g) => g.length > 1)
  },
  connect: ({ path, type, kit }) => {
    if (type === 'New Vault') {
      vaults.set(path, Vault.create(path, kit))
      type = 'Vault'
    } else if (type === 'Vault') vaults.set(path, new Vault(path, kit))
    else ordinary(path)
    const s = fs.statSync(path, { bigint: true })
    check(s.isDirectory())
    return db.put('locations', {
      id: path,
      path,
      name: p.basename(path) || path,
      type,
      identity: [s.dev, s.ino].join(':'),
    })
  },
  disconnect: ({ path }) => {
    vaults.delete(path)
    db.drop('locations', path)
  },
  unlock: ({ path, kit }) => {
    vaults.set(path, new Vault(path, kit))
  },
  lock: ({ path }) => {
    vaults.delete(path)
  },
  vault: ({ path }) => vaultFor(path).refresh(),
  vaultPreview: ({ path, id }) => {
    const v = vaultFor(path),
      item = v.items.find((i) => i.id === id),
      ext = p.extname(item.path).toLowerCase().slice(1)
    const data = v.read(id, (settings().preview || 8) * 1024 * 1024)
    if (['jpg', 'jpeg', 'webp', 'png', 'gif'].includes(ext))
      return { image: 'data:image/' + ext + ';base64,' + data.toString('base64') }
    check(
      ['json', 'md', 'txt', 'csv', 'html', 'xml', 'log'].includes(ext),
      'Export to preview this file type.'
    )
    return { text: data.subarray(0, 65536).toString() }
  },
  layout: ({ path, app, method, id }) => {
    const key = path + '|' + app
    if (method === 'stop') return db.drop('layouts', key)
    const v = vaultFor(path)
    const result = require('./layout').layout(v, app, method === 'daily' ? 'save' : method, id)
    if (method === 'daily') db.put('layouts', { id: key, path, app, vault: v.id, last: Date.now() })
    return result
  },
  vaultAction: ({ path, ids, action, folder }) => {
    const v = vaultFor(path)
    v.refresh()
    for (const id of ids) {
      const item = v.items.find((x) => x.id === id)
      check(item)
      if (action === 'export' || action === 'verify') v.restore(item, folder, progress)
      else v.update(id, action)
    }
  },
  copy: ({ paths, folder, base, identities }) => {
    const loc = db.get('locations', folder)
    if (loc) {
      const s = fs.statSync(folder, { bigint: true })
      check(loc.identity === [s.dev, s.ino].join(':'), 'Reconnect the original drive.')
    }
    return paths.map((path, index) => {
      if (identities?.[index])
        check(identities[index] === stamp(path), 'File changed since review. Choose it again.')
      const rel = base ? p.relative(base, path).split(p.sep).join('/') : p.basename(path)
      if (loc?.type === 'Vault') {
        const item = vaultFor(folder).store(path, rel, progress)
        return save({
          type: 'Vault import',
          id: uid(),
          source: path,
          target: folder,
          item,
          time: Date.now(),
          size: fs.statSync(path).size,
        })
      }
      return fileCopy(path, folder, loc?.type === 'Sync' ? 'Sync staging' : 'Copy', rel)
    })
  },
  offline: ({ paths }) => paths.map(offline),
  checkOfflineRemoval: ({ id }) => {
    const j = db.get('activity', id)
    check(j.type === 'Offline' && !j.removed)
    verified(j)
    check(
      stamp(j.source) === j.identity && digest(j.source, progress) === j.hash,
      'Original changed or missing.'
    )
    return { ...j, snapshotIdentity: reviewedFile(j.target) }
  },
  resume: ({ id }) => {
    const j = db.get('activity', id)
    check(j.pending)
    if (fs.existsSync(j.target) && j.hash && digest(j.target, progress) === j.hash) {
      if (['Organize', 'Undo'].includes(j.type))
        check(!fs.existsSync(j.source), 'Both paths exist. Review them manually.')
      return save({ ...j, pending: false })
    }
    return run(j)
  },
  forget: ({ id }) => {
    check(db.get('activity', id).pending)
    db.drop('activity', id)
  },
  restore: ({ id, folder }) => {
    const j = db.get('activity', id)
    if (j.item) {
      const v = vaultFor(j.target)
      return v.restore(
        v.items.find((x) => x.id === j.item),
        folder,
        progress
      )
    }
    verified(j)
    return fileCopy(j.target, folder, 'Restore', p.basename(j.source))
  },
  verify: ({ id, original }) => {
    const j = db.get('activity', id)
    verified(j)
    if (original) {
      check(
        j.type === 'Copy' &&
          stamp(j.source) === j.identity &&
          fs.statSync(j.source).dev !== fs.statSync(j.target).dev,
        'Use a verified copy on a separate volume.'
      )
      const tmp = fs.mkdtempSync(p.join(root, 'verify-'))
      try {
        const target = p.join(tmp, 'check')
        fs.copyFileSync(j.target, target, fs.constants.COPYFILE_EXCL)
        check(
          digest(target, progress) === j.hash &&
            digest(j.source, progress) === j.hash &&
            stamp(j.source) === j.identity
        )
      } finally {
        fs.rmSync(tmp, { recursive: true, force: true })
      }
    }
    return j
  },
  organize: ({ changes, base }) => changes.map((x) => organize(x.path, x.folder, x.name, base, x.identity)),
  undo: ({ id }) => {
    const j = db.get('activity', id)
    check(j.type === 'Organize' && !j.undone)
    verified(j)
    run(job('Undo', j.target, j.source))
    save({ ...j, undone: true })
  },
  trashCheck: ({ path, expected, reviewed }) => {
    const identity = reviewedFile(path, reviewed),
      hash = digest(path, progress)
    check(identity === stamp(path) && (!expected || hash === expected))
    return {
      id: uid(),
      type: 'Recycle',
      source: path,
      time: Date.now(),
      size: fs.statSync(path).size,
      hash,
      identity,
    }
  },
  record: save,
  send: ({ path, folder }) => send(path, folder, progress),
  receive: ({ path, folder, code }) => receive(path, folder, code, progress),
  addJob: (j) => {
    j.id = uid()
    j.seen = {}
    j.waiting = {}
    j.candidates = []
    if (j.mode === 'Watch Downloads' || j.future)
      for (const x of snapshot(j.path, { shallow: true }).items) j.seen[x.path] = stamp(x.path)
    db.put('jobs', j)
  },
  editJob: ({ id, remove, clear }) => {
    const j = db.get('jobs', id)
    if (remove) db.drop('jobs', id)
    else {
      if (clear) {
        for (const x of j.candidates) j.seen[x.path] = x.identity
        j.candidates = []
      } else j.paused = !j.paused
      db.put('jobs', j)
    }
  },
  tick: ({ id, preview }) => {
    const results = []
    if (!preview)
      for (const plan of db.list('layouts')) {
        const v = vaults.get(plan.path)
        if (v?.id !== plan.vault || new Date(plan.last).toDateString() === new Date().toDateString()) continue
        try {
          require('./layout').layout(v, plan.app, 'save')
          plan.error = null
          plan.last = Date.now()
        } catch (e) {
          plan.error = e.message
        }
        db.put('layouts', plan)
      }
    for (const j of db.list('jobs')) {
      if ((id && id !== j.id) || (!id && j.paused)) continue
      try {
        const items = snapshot(j.path, {
          shallow: j.mode !== 'Pin Folder',
          includeSync: j.mode === 'Pin Folder',
        }).items
        const waiting = {},
          candidates = []
        for (const x of items.filter((x) => matches(x, j))) {
          const identity = stamp(x.path)
          if (j.seen[x.path] === identity || (x.linked && j.mode !== 'Pin Folder')) continue
          waiting[x.path] = identity
          if (preview) {
            results.push(x)
            continue
          }
          if (j.waiting[x.path] !== identity) continue
          if (j.mode === 'Pin Folder') offline(x.path)
          else if (j.auto) organize(x.path, j.folder, x.name, undefined, identity)
          else {
            candidates.push({ ...x, identity })
            continue
          }
          j.seen[x.path] = identity
        }
        if (!preview) {
          j.candidates = candidates
          j.waiting = waiting
          j.error = null
          j.last = Date.now()
        }
      } catch (e) {
        j.error = e.message
        if (preview) throw e
      }
      db.put('jobs', j)
    }
    return results
  },
}
parentPort.on('message', ({ id, action, args }) => {
  try {
    check(Object.hasOwn(operations, action), 'Unknown action.')
    parentPort.postMessage({ id, result: operations[action](args) })
  } catch (e) {
    parentPort.postMessage({ id, error: e.message })
  }
})
