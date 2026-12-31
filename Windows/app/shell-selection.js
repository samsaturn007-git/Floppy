const fs = require('node:fs')
const p = require('node:path')
const { check, safe, info, reviewedFile, ordinary } = require('./files')
const { protect, inside } = require('./scope')
const native = require('./native')
function directory(path, db, root) {
  protect(path, db, root)
  const stat = fs.lstatSync(path, { bigint: true })
  check(stat.isDirectory(), 'Choose a local folder.')
  return { path, identity: [stat.dev, stat.ino].join(':'), volume: native.volume(path) }
}
function makeFolder({ path, identity, volume, name }, db, root) {
  const current = directory(path, db, root)
  check(
    identity === current.identity && volume && volume === current.volume,
    'Folder or disk changed. Review again.'
  )
  const target = p.join(path, safe(name))
  check(!fs.existsSync(target), 'This name is already in use. Choose another.')
  fs.mkdirSync(target, { mode: 0o700 })
  ordinary(target)
  return target
}
function selection({ paths, quick }, db, root) {
  check(
    Array.isArray(paths) &&
      paths.length > 0 &&
      paths.length <= 20 &&
      paths.every(
        (path) =>
          typeof path === 'string' &&
          p.isAbsolute(path) &&
          p.resolve(path) === path &&
          native.local(path) &&
          !path.startsWith('\\\\')
      ),
    'Choose up to 20 local files or a single folder.'
  )
  if (quick && paths.length === 1 && fs.lstatSync(paths[0]).isDirectory())
    return { directory: directory(paths[0], db, root) }
  const folder = p.dirname(paths[0])
  const seen = new Set()
  const files = paths.map((path) => {
    if (!quick) check(!p.relative(folder, p.dirname(path)), 'Choose files in one local folder.')
    check(
      !/^(\.floppy-|.*\.(floppykit|part|crdownload)$)/i.test(p.basename(path)),
      'Skip recovery kits and unfinished downloads.'
    )
    const sync = db.list('locations').filter((x) => x.type === 'Sync')
    check(!sync.some((x) => inside(path, x.path)), 'Choose files outside synced folders.')
    protect(path, db, root)
    const real = fs.realpathSync.native(path)
    check(
      !inside(real, fs.realpathSync.native(root)) &&
        !sync.some((x) => fs.existsSync(x.path) && inside(real, fs.realpathSync.native(x.path))) &&
        !db.list('accounts').some((a) => a.path && inside(real, a.path)),
      'Choose files outside synced folders and Floppy data.'
    )
    const id = reviewedFile(path)
    check(!seen.has(id), 'Choose each file once.')
    seen.add(id)
    return info(path)
  })
  return { files, folder: paths.every((x) => !p.relative(folder, p.dirname(x))) ? folder : undefined }
}
module.exports = { directory, makeFolder, selection }
