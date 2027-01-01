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
const scope = require('./scope'),
  native = require('./native'),
  library = require('./library')
const { Vault, send, receive } = require('./crypto')
const { root, stop } = workerData,
  db = require('./state')(root),
  vaults = new Map()
let last = 0
let measureFlag
function stopped() {
  return measureFlag ? Atomics.load(measureFlag, 0) : Atomics.load(stop, 0)
}
function progress(done, total, label) {
  if (stopped()) throw Error('Stopped. Check Activity before trying again.')
  if (Date.now() - last > 140) {
    last = Date.now()
    parentPort.postMessage({ progress: { done, total, label } })
  }
}
const settings = () => db.get('settings', 'user') || {}
const snapshots = require('./snapshots')(db, require('node:os').homedir())
const save = (j) => db.put('activity', j)
const job = (type, source, target, ref = {}) =>
  save({
    ...ref,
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
  const folder = p.join(root, 'Offline')
  fs.mkdirSync(folder, { recursive: true })
  ordinary(file)
  check(!/\.floppykit$/i.test(file), 'Store recovery kits separately.')
  const j = run(
    db.atomic(() => {
      const pending = job('Offline', file, free(child(folder, p.basename(file))))
      // This row already holds the reservation.
      require('./pins').reserve(db, 0)
      return pending
    })
  )
  fs.chmodSync(j.target, 0o444)
  return j
}
function snapshot(dir, options = {}) {
  const excluded = [root, ...(settings().exclude || [])]
  if (!options.includeSync)
    excluded.push(
      ...db
        .list('locations')
        .filter((x) => ['Vault', 'Sync'].includes(x.type))
        .map((x) => x.path)
    )
  if (!options.includeSync) check(scope.permitted(dir, db), 'Folder excluded from scans.')
  return scan(dir, { progress, exclude: excluded, ...options })
}
function organize(source, folder, name, base = p.dirname(source), identity) {
  localOrganizationPath(source)
  check(
    scope.permitted(source, db) &&
      !db
        .list('keepers')
        .some((x) => x.path.toLowerCase() === source.toLowerCase() || x.identity === identity),
    'This file is excluded or locked.'
  )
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
  const result = run(job('Organize', source, target))
  if (db.get('shelf', before)) db.put('shelf', { ...info(target), id: before })
  return result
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
      !/(?:^|[\\/])(onedrive(?: - [^\\/]*)?|dropbox|pcloud(?: drive| sync)?|drime(?: drive| sync)?|google drive|icloud drive)(?:[\\/]|$)/i.test(
        file
      ) &&
      !db.list('locations').some((x) => x.type === 'Sync' && inDir(x.path)),
    'Choose local files outside synced folders and Floppy data.'
  )
}
function reviewedPhoto(path, identity) {
  localOrganizationPath(path)
  check(identity && reviewedFile(path, identity) === identity)
  const x = info(path)
  check(
    ['jpg', 'jpeg', 'png'].includes(x.ext) && x.size > 0 && x.size <= 8 * 1024 * 1024,
    'Choose a local JPEG or PNG up to 8 MB.'
  )
  check(
    !db
      .list('accounts')
      .some(
        (a) => a.path && !p.relative(a.path, path).startsWith('..') && !p.isAbsolute(p.relative(a.path, path))
      ),
    'Choose an image outside a connected folder.'
  )
  return x
}
const savedText = require('./search-index').index(db, root)
const operations = {
  saveText: ({ files, texts, key }) =>
    savedText.save(files, texts, operations.origins({ items: files }), key),
  searchText: ({ query, key }) => savedText.search(query, key),
  clearText: () => savedText.forget(),
  selection: (args) => require('./shell-selection').selection(args, db, root),
  directory: ({ path }) => require('./shell-selection').directory(path, db, root),
  makeFolder: (args) => require('./shell-selection').makeFolder(args, db, root),
  saveDownload: (args) => require('./recovery-copy')({ db, root, progress }, args),
  state() {
    const result = { settings: settings(), unlocked: [...vaults.keys()] }
    for (const k of [
      'activity',
      'uploads',
      'keepers',
      'shelf',
      'collections',
      'volumes',
      'care',
      'removal',
      'locations',
      'jobs',
      'transfers',
      'layouts',
      'requests',
      'accounts',
      'grants',
    ])
      result[k] = db.list(k)
    result.placements = require('./batches').status(db, result.activity, result.uploads)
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
  settings(x) {
    if (x.snapshots === false || 'exclude' in x) snapshots.clear()
    return db.put('settings', { ...settings(), ...x, id: 'user' })
  },
  restoreScans: snapshots.restore,
  saveScan: snapshots.save,
  saveMatches: snapshots.matches,
  clearScans: snapshots.clear,
  careReview({ roots, processes, level }) {
    return require('./care').inspect({ roots, processes, level, db, progress })
  },
  careFiles({ entry }) {
    return require('./care').cacheFiles(entry, db, progress)
  },
  project({ path, processes }) {
    scope.protect(path, db, root)
    const care = require('./care')
    return { ...care.project(path, processes), storage: care.projectStorage(path, db, progress) }
  },
  scan({ path, drive, key, signal, request, personal }) {
    const checkpoint = () => {
      if (signal) {
        while (Atomics.load(signal, 0) === 1 && !Atomics.load(stop, 0)) Atomics.wait(signal, 0, 1, 120)
        if (Atomics.load(signal, 0) === 2) throw Error('Scan cancelled')
      }
      if (Atomics.load(stop, 0)) throw Error('Stopped.')
    }
    checkpoint()
    const result = snapshot(path, {
      includeSync: drive,
      progress: checkpoint,
      personal,
      meter: signal
        ? (reading) => {
            checkpoint()
            parentPort.postMessage({ scanMeter: { request, ...reading } })
          }
        : undefined,
    })
    checkpoint()
    if (drive) return result
    const id = native.volume(path) + '|' + path
    const { changes, current } = library.compare(db.get('history', id)?.entries, result.items)
    result.changes = changes
    db.put('history', { id, path, schema: 1, time: Date.now(), entries: current })
    require('./search-index').reconcile(db, root, result.items, checkpoint)
    if (key) savedText.attach(result.items, key)
    const selected = new Set(db.get('selection', path)?.ids)
    const keepers = new Set(db.list('keepers').map((k) => k.path))
    checkpoint()
    for (const item of result.items) {
      item.selected = selected.has(item.identity)
      item.keeper = keepers.has(item.path)
    }
    return result
  },
  remember({ path, ids }) {
    db.put('selection', { id: path, ids })
  },
  forgetLibrary({ path }) {
    snapshots.clear()
    savedText.forget(path)
    for (const x of db.list('history'))
      if (scope.inside(x.path || x.id.slice(x.id.indexOf('|') + 1), path)) db.drop('history', x.id)
    for (const x of db.list('collections'))
      if (scope.inside(x.path, path) || scope.inside(path, x.path)) db.drop('collections', x.id)
    for (const x of db.list('selection')) if (scope.inside(x.id, path)) db.drop('selection', x.id)
    for (const x of db.list('shelf')) if (scope.inside(x.path, path)) db.drop('shelf', x.id)
    for (const x of db.list('grants'))
      if (scope.inside(x.path, path) || scope.inside(path, x.path)) db.drop('grants', x.id)
    operations.settings({ last: null })
  },
  collection({ path, name, items, remove }) {
    if (remove) return db.drop('collections', remove)
    scope.protect(path, db, root)
    check(
      name.trim() && name.length <= 80 && items.length >= 1 && items.length <= 500,
      'Name a collection of 1–500 files.'
    )
    const ids = items.map((x) => {
      check(scope.inside(x.path, path) && x.identity)
      scope.protect(x.path, db, root)
      return reviewedFile(x.path, x.identity)
    })
    return db.put('collections', { id: uid(), schema: 1, path, name, ids, time: Date.now() })
  },
  favoriteReview({ items, folder, moveFiles, confirmed }) {
    const loc = db.get('locations', folder)
    check(
      loc?.type === 'Folder' && items.length >= 1 && items.length <= 20,
      'Choose a connected local folder and up to 20 files.'
    )
    scope.protect(folder, db, root)
    const checkFolder = () => {
      const s = fs.statSync(ordinary(folder), { bigint: true })
      check(s.isDirectory() && loc.identity === [s.dev, s.ino].join(':'), 'Reconnect the original folder.')
    }
    checkFolder()
    const names = new Set()
    const plan = items.map((x) => {
      scope.protect(x.path, db, root)
      check(x.identity && reviewedFile(x.path, x.identity) === x.identity)
      const name = safe(p.basename(x.path))
      const target = p.join(folder, name)
      check(
        !names.has(name.toLowerCase()) && !fs.existsSync(target),
        'A name is already in use. Choose another folder or rename first.'
      )
      names.add(name.toLowerCase())
      if (moveFiles)
        check(
          native.volume(folder) &&
            native.volume(folder) === native.volume(x.path) &&
            !db.list('keepers').some((k) => k.identity === x.identity),
          'Move within one volume and keep protected files in place.'
        )
      return { path: x.path, identity: x.identity, target }
    })
    if (!confirmed) return { plan, folderId: loc.identity }
    check(
      confirmed.folderId === loc.identity && JSON.stringify(plan) === JSON.stringify(confirmed.plan),
      'Review changed destinations.'
    )
    return plan.map((x) => {
      progress()
      checkFolder()
      check(!fs.existsSync(x.target))
      reviewedFile(x.path, x.identity)
      if (moveFiles) return organize(x.path, '', p.basename(x.path), folder, x.identity)
      return run(job('Copy', x.path, x.target))
    })
  },
  shelf({ items, remove }) {
    if (remove) return db.drop('shelf', remove)
    for (const x of items) {
      scope.protect(x.path, db, root)
      reviewedFile(x.path, x.identity)
      db.put('shelf', { ...info(x.path), id: x.identity })
    }
  },
  lockKeeper({ path, identity, hash, unlock, replace }) {
    if (unlock) {
      db.drop('keepers', hash)
      return
    }
    return require('./search-index').lockKeeper(db, root, { path, identity, hash, replace }, progress)
  },
  placementFiles({ items }) {
    const files = []
    for (const x of items)
      try {
        files.push(scope.placement(x, db, root))
      } catch {}
    return files
  },
  origins({ items }) {
    return items.map((x) => {
      try {
        scope.protect(x.path, db, root)
        reviewedFile(x.path, x.identity)
        if (process.platform === 'win32') {
          const fd = fs.openSync(x.path + ':Zone.Identifier', 'r')
          try {
            const b = Buffer.alloc(8192)
            return library.origin(b.toString('utf8', 0, fs.readSync(fd, b)))
          } finally {
            fs.closeSync(fd)
          }
        }
      } catch {}
      return 'unknown'
    })
  },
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
        if (stopped()) throw e
      }
    }
    return items.sort((a, b) => b.size - a.size)
  },
  inspect: ({ path }) => inspect(path),
  photoInput({ path, identity }) {
    const x = reviewedPhoto(path, identity)
    const fd = fs.openSync(path, 'r')
    try {
      const data = require('./files').read(fd, x.size)
      reviewedFile(path, identity)
      return data
    } finally {
      fs.closeSync(fd)
    }
  },
  exportImage({ path, identity, limit, buffer }) {
    reviewedPhoto(path, identity)
    const data = Buffer.from(buffer)
    check(
      [100000, 500000, 1000000, 2000000].includes(limit) &&
        data.length <= limit &&
        require('./image-export').staticPhoto(data, 'jpg') &&
        data.readUInt16BE(data.length - 2) === 0xffd9,
      'Invalid JPEG or file size limit exceeded.'
    )
    const { staged, write } = require('./files')
    const output = free(p.join(p.dirname(path), safe(p.parse(path).name.slice(0, 60) + ' - Fitted.jpg')))
    return staged(
      output,
      (fd) => {
        write(fd, data)
        reviewedFile(path, identity)
      },
      require('node:crypto').hash('sha256', data)
    )
  },
  files: ({ paths }) =>
    paths.flatMap((path) =>
      fs.lstatSync(path).isDirectory() ? snapshot(path).items : [info(ordinary(path))]
    ),
  duplicates: ({ files, localOnly = false }) => {
    const unique = new Set()
    const eligible = files.filter((x) => {
      if (!x.size || x.linked || !x.identity || unique.has(x.identity)) return false
      unique.add(x.identity)
      return true
    })
    const sizes = Map.groupBy(eligible, (x) => x.size),
      hashes = new Map()
    let compared = 0
    const total = [...sizes.values()].reduce((n, g) => n + (g.length > 1 ? g.length * g[0].size : 0), 0)
    for (const group of sizes.values())
      if (group.length > 1)
        for (const x of group) {
          try {
            if (localOnly) {
              if (!native.local(x.path) || native.blocked(x.path) || !scope.permitted(x.path, db)) continue
              ordinary(x.path)
            }
            const stat = fs.lstatSync(x.path, { bigint: true })
            if (!stat.isFile() || stat.nlink !== 1n || stamp(x.path, stat) !== x.identity) continue
            const hash = digest(x.path, (n) => progress(compared + n, total, 'Comparing files'))
            compared += x.size
            if (stamp(x.path) !== x.identity) continue
            if (!hashes.has(hash)) hashes.set(hash, [])
            hashes.get(hash).push({ ...x, hash })
          } catch (e) {
            if (!localOnly || stopped()) throw e
          }
        }
    return [...hashes.values()]
      .filter((g) => g.length > 1)
      .map((g) => g.filter((x, i) => !i || require('./files').equalBytes(x.path, g[0].path, progress)))
      .filter((g) => g.length > 1)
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
  plannedCopy({ file, folder, folderId, batch, entry }) {
    const s = fs.statSync(ordinary(folder), { bigint: true })
    check(folderId === [s.dev, s.ino].join(':') && p.dirname(file.to) === folder && !fs.existsSync(file.to))
    reviewedFile(file.path, file.identity)
    return run(job('Copy', file.path, file.to, { batch, entry }))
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
    if (!j.pin)
      check(
        stamp(j.source) === j.identity && digest(j.source, progress) === j.hash,
        'Original changed or missing.'
      )
    return { ...j, snapshotIdentity: reviewedFile(j.target) }
  },
  resume: ({ id }) => {
    const j = db.get('activity', id)
    check(j.pending)
    if (j.type === 'Offline') db.atomic(() => require('./pins').reserve(db, 0))
    if (fs.existsSync(j.target) && j.hash && digest(j.target, progress) === j.hash) {
      if (j.type === 'Offline') fs.chmodSync(j.target, 0o444)
      if (['Organize', 'Undo'].includes(j.type))
        check(!fs.existsSync(j.source), 'Both paths exist. Review them manually.')
      return save({ ...j, pending: false })
    }
    const result = run(j)
    if (j.type === 'Offline') fs.chmodSync(j.target, 0o444)
    return result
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
    check(
      j.identity === reviewedFile(j.target, j.identity) &&
        !db.list('keepers').some((x) => x.identity === j.identity),
      'This file has changed or is protected.'
    )
    run(job('Undo', j.target, j.source))
    if (db.get('shelf', j.identity)) db.put('shelf', { ...info(j.source), id: j.identity })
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
  cacheExport({ path, folder, identity, name }) {
    const cache = p.join(root, 'Cache')
    const item = require('./cloud')
      .cached(cache)
      .items.find((x) => x.path === path && x.identity === identity)
    check(item, 'This edit is partial or changed. Preserve the cache.')
    return fileCopy(item.path, folder, 'Recovered edit', p.basename(item.name))
  },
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
    measureFlag = args?.flag instanceof Int32Array ? args.flag : undefined
    check(Object.hasOwn(operations, action), 'Unknown action.')
    parentPort.postMessage({ id, result: operations[action](args) })
  } catch (e) {
    parentPort.postMessage({ id, error: e.message })
  }
})
