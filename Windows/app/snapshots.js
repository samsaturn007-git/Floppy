// Keep replaceable scan inventories separate from receipts, saved text and the
// change log. Run on the engine worker so large results never block tray IPC.
const fs = require('node:fs')
const native = require('./native')
const scope = require('./scope')
const { uid, ordinary } = require('./files')
const kinds = ['Last folder', 'My files', 'This PC', 'disk', 'apps']
const fields = (x, keys) => Object.fromEntries(keys.split(' ').map((k) => [k, x[k]]))
const file = (x) =>
  fields(x, 'path name ext identity linked size allocated allocationKnown access modified kind')
const folder = (x) => fields(x, 'path name size folder group')
function identity(path) {
  if (!native.local(path)) throw Error('Local scans only.')
  fs.accessSync(path, fs.constants.R_OK)
  const s = fs.statSync(ordinary(path), { bigint: true })
  if (!s.isDirectory() || fs.existsSync(require('node:path').join(path, 'Floppy.v1')))
    throw Error('Folder unavailable.')
  return [path, native.volume(path), String(s.dev), String(s.ino)]
}
function snapshots(db, home) {
  const settings = () => db.get('settings', 'user') || {}
  const context = () =>
    JSON.stringify([
      identity(home),
      [...(settings().exclude || [])].sort(),
      db
        .list('locations')
        .filter((x) => ['Vault', 'Sync'].includes(x.type))
        .map((x) => x.path)
        .sort(),
    ])
  function clear() {
    db.atomic(() => {
      for (const id of kinds) db.drop('snapshots', id)
    })
  }
  function save({ id, data }) {
    if (settings().snapshots === false || !kinds.includes(id)) return
    const entry = { id, version: 1, time: Date.now(), token: uid(), context: context() }
    if (id === 'apps') entry.data = data.map((x) => fields(x, 'name publisher path version size'))
    else {
      const paths = data.roots || [data.root]
      if (!paths.length || paths.some((path) => !scope.permitted(path, db))) return
      entry.roots = paths.map(identity)
      entry.data = { ...fields(data, 'root total skipped'), folders: (data.folders || []).map(folder) }
      if (id === 'disk') entry.data.groups = data.groups
      else {
        Object.assign(entry.data, {
          scope: id,
          profile: id === 'My files',
          roots: data.roots,
          items: data.items.map(file),
        })
      }
    }
    db.put('snapshots', entry)
    return entry.token
  }
  function matches({ id, token, groups }) {
    if (!token || !kinds.slice(0, 3).includes(id) || settings().snapshots === false) return
    const entry = db.get('snapshots', id)
    if (entry?.token !== token || entry.context !== context()) return
    entry.minimum = settings().duplicateSize || 'Any size'
    entry.matches = groups.map((g) => g.map((x) => ({ identity: x.identity, hash: x.hash })))
    db.put('snapshots', entry)
  }
  function restore({ requested, last, personal, volume }) {
    if (settings().snapshots === false) return {}
    const result = {},
      key = context()
    // Use insertion order to find the latest inventory without loading every file list.
    for (const id of [
      'apps',
      'disk',
      ...(requested ? [requested] : db.ids('snapshots').filter((x) => kinds.slice(0, 3).includes(x))),
    ]) {
      if (result.files && id !== 'apps' && id !== 'disk') continue
      try {
        const entry = db.get('snapshots', id)
        if (entry?.version !== 1 || entry.context !== key) continue
        const { data, time, token, roots, matches } = entry
        if (id === 'apps') {
          result.apps = data
          result.appTime = time
          continue
        }
        if (id === 'disk' && data.root !== volume) continue
        if (id === 'Last folder' && requested && last && data.root !== last) continue
        if (id === 'My files' && data.roots.some((path) => !personal.includes(path))) continue
        if (
          roots.some(
            (r) => !scope.permitted(r[0], db) || JSON.stringify(r) !== JSON.stringify(identity(r[0]))
          )
        )
          continue
        if (id === 'disk') {
          result.disk = { ...data, savedAt: time }
          continue
        }
        const keepers = new Set(db.list('keepers').map((x) => x.path))
        for (const x of data.items) x.keeper = keepers.has(x.path)
        if (!data.items.every((x) => roots.some(([root]) => scope.inside(x.path, root)))) continue
        if (matches && entry.minimum === (settings().duplicateSize || 'Any size')) {
          const byID = new Map(data.items.map((x) => [x.identity, x]))
          data.matches = matches
            .map((g) => g.map((x) => ({ ...byID.get(x.identity), hash: x.hash })).filter((x) => x.path))
            .filter((g) => g.length > 1)
        }
        result.files = { ...data, savedAt: time, token }
      } catch {
        /* Detached or replaced root. A fresh scan can take its place. */
      }
    }
    return result
  }
  return { clear, save, restore, matches }
}
module.exports = snapshots
