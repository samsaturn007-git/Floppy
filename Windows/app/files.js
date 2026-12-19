// Synchronous file operations run on a worker, never on the renderer thread.
const fs = require('node:fs'),
  p = require('node:path'),
  crypto = require('node:crypto')
const uid = () => crypto.randomUUID().toUpperCase(),
  block = 1 << 20
function check(ok, msg = 'File changed. Review it again.') {
  if (!ok) throw Error(msg)
}
function safe(name) {
  check(
    typeof name === 'string' &&
      name.length &&
      !/[<>:"/\\|?*\x00-\x1f]|[. ]$|^(?:con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³])(?:\.|$)/i.test(name) &&
      Buffer.byteLength(name) <= 255,
    'Invalid Windows filename.'
  )
  return name
}
function ordinary(path) {
  path = p.resolve(path)
  for (let dir = path; ; dir = p.dirname(dir)) {
    check(!fs.lstatSync(dir).isSymbolicLink(), 'Links and junctions are excluded.')
    check(!fs.existsSync(p.join(dir, 'Floppy.v1')), 'Choose a location outside a vault.')
    if (p.dirname(dir) === dir) break
  }
  return path
}
function child(dir, rel) {
  ordinary(dir)
  const parts = rel.split('/').map(safe),
    name = parts.pop()
  for (const part of parts) {
    dir = p.join(dir, part)
    if (!fs.existsSync(dir)) fs.mkdirSync(dir)
    ordinary(dir)
  }
  return p.join(dir, name)
}
function free(path) {
  const { dir, name, ext } = p.parse(path)
  for (let i = 2; fs.existsSync(path); i++) path = p.join(dir, name + ' (' + i + ')' + ext)
  return path
}
function stamp(path, s = fs.lstatSync(path, { bigint: true })) {
  check(s.isFile(), 'Choose a regular file.')
  return [s.dev, s.ino, s.size, s.mtimeNs].join(':')
}
function reviewedFile(path, identity) {
  ordinary(path)
  const s = fs.lstatSync(path, { bigint: true })
  check(s.isFile() && s.nlink === 1n, 'Keep hard-linked files in place.')
  const current = stamp(path, s)
  check(!identity || current === identity, 'File changed since review. Rescan first.')
  return current
}
function read(fd, n, offset = null) {
  const b = Buffer.allocUnsafe(n)
  let i = 0
  while (i < n) {
    let r = fs.readSync(fd, b, i, n - i, offset === null ? null : offset + i)
    check(r, 'Incomplete file.')
    i += r
  }
  return b
}
function write(fd, b) {
  let i = 0
  while (i < b.length) {
    let r = fs.writeSync(fd, b, i, b.length - i)
    check(r, 'Cannot write file.')
    i += r
  }
}
function digest(path, progress = () => {}) {
  const before = stamp(path),
    h = crypto.createHash('sha256'),
    fd = fs.openSync(path, 'r')
  try {
    const n = fs.fstatSync(fd).size
    for (let i = 0; i < n; i += block) {
      progress(i, n, 'Verifying')
      h.update(read(fd, Math.min(n - i, block)))
    }
    check(before === stamp(path))
    return h.digest('hex')
  } finally {
    fs.closeSync(fd)
  }
}
function publish(tmp, target) {
  // Atomic no-replace on NTFS. For other volumes use exclusive creation.
  try {
    fs.linkSync(tmp, target)
  } catch (e) {
    if (e.code === 'EEXIST') throw e
    fs.copyFileSync(tmp, target, fs.constants.COPYFILE_EXCL)
    check(digest(tmp) === digest(target), 'Readback failed. Staging file retained.')
  }
  fs.unlinkSync(tmp)
  return target
}
function staged(target, run, expected, external = false) {
  const tmp = p.join(p.dirname(target), '.floppy-' + uid() + '.part'),
    fd = fs.openSync(tmp, 'wx', 0o600)
  try {
    try {
      run(fd)
      fs.fsyncSync(fd)
    } finally {
      fs.closeSync(fd)
    }
    if (expected) check(digest(tmp) === expected, 'Readback failed.')
    if (external && process.platform === 'win32')
      fs.writeFileSync(tmp + ':Zone.Identifier', '[ZoneTransfer]\r\nZoneId=3\r\n')
    return publish(tmp, target)
  } finally {
    if (fs.existsSync(tmp)) fs.unlinkSync(tmp)
  }
}
function copy(job, progress = () => {}, save = () => {}) {
  const { source, tmp, target, identity } = job
  ordinary(source)
  ordinary(p.dirname(target))
  check(stamp(source) === identity && !fs.existsSync(target), 'Source or destination changed.')
  const input = fs.openSync(source, 'r')
  try {
    const n = fs.fstatSync(input).size,
      hash = crypto.createHash('sha256')
    if (fs.existsSync(tmp)) {
      const stat = fs.lstatSync(tmp, { bigint: true })
      check(
        stat.isFile() && stat.nlink === 1n && job.partial === [stat.dev, stat.ino].join(':'),
        'Staging file changed.'
      )
    }
    const output = fs.openSync(tmp, fs.existsSync(tmp) ? 'r+' : 'wx+', 0o600)
    try {
      const stat = fs.fstatSync(output, { bigint: true }),
        size = Number(stat.size)
      job.partial = [stat.dev, stat.ino].join(':')
      save(job)
      check(size <= n)
      for (let i = 0; i < n; i += block) {
        progress(i, n, 'Copying')
        const b = read(input, Math.min(block, n - i))
        hash.update(b)
        const k = Math.min(b.length, Math.max(0, size - i))
        if (k) check(b.subarray(0, k).equals(read(output, k, i)), 'Saved bytes differ from source.')
        if (k < b.length)
          check(
            fs.writeSync(output, b, k, b.length - k, i + k) === b.length - k,
            'Incomplete write. Resume in Activity.'
          )
      }
      fs.fsyncSync(output)
    } finally {
      fs.closeSync(output)
    }
    job.hash = hash.digest('hex')
    check(digest(tmp, progress) === job.hash && identity === stamp(source))
    const { atime, mtime } = fs.statSync(source)
    if (process.platform === 'win32') {
      const zone = source + ':Zone.Identifier'
      if (fs.existsSync(zone)) fs.writeFileSync(tmp + ':Zone.Identifier', fs.readFileSync(zone))
    }
    fs.utimesSync(tmp, atime, mtime)
    save(job)
    publish(tmp, target)
    check(
      digest(target, progress) === job.hash && identity === stamp(source),
      'Final verification failed. Keep both files.'
    )
    return job
  } finally {
    fs.closeSync(input)
  }
}
function move(source, target, identity, hash) {
  ordinary(source)
  ordinary(p.dirname(target))
  check(identity === reviewedFile(source, identity) && hash === digest(source))
  fs.linkSync(source, target)
  check(stamp(target) === identity && stamp(source) === identity)
  fs.unlinkSync(source)
}
const kinds = {
  Documents: 'doc docx xls xlsx ppt pptx txt csv md pdf rtf odt json',
  Images: 'jpg jpeg png gif tiff heic bmp webp svg',
  Video: 'avi mp4 m4v mkv mov webm',
  Audio: 'aac wav flac mp3 m4a ogg',
  Archives: 'zip rar gz 7z tar',
  Installers: 'exe msi msix dmg pkg iso',
  Code: 'js ts jsx tsx css html go swift py cs cpp java rs',
}
function info(path, s = fs.lstatSync(path, { bigint: true })) {
  const name = p.basename(path),
    ext = p.extname(name).slice(1).toLowerCase()
  return {
    path,
    name,
    ext,
    identity: stamp(path, s),
    linked: s.nlink > 1,
    size: Number(s.size),
    allocated: s.blocks ? Number(s.blocks) * 512 : Number(s.size),
    access: Number(s.atimeMs),
    modified: Number(s.mtimeMs),
    kind: Object.keys(kinds).find((k) => kinds[k].split(' ').includes(ext)) || 'Other',
  }
}
function scan(
  root,
  {
    disk = false,
    shallow = false,
    limit = Infinity,
    includeSync = false,
    progress = () => {},
    exclude = [],
  } = {}
) {
  ordinary(root)
  const seen = new Set(),
    items = [],
    folders = new Map(),
    stack = [[root, null]],
    groups = {},
    dev = fs.statSync(root, { bigint: true }).dev
  let skipped = 0,
    total = 0,
    count = 0
  while (stack.length && items.length < limit) {
    const [dir, group] = stack.pop()
    let names
    try {
      if (fs.existsSync(p.join(dir, 'Floppy.v1')) || exclude.includes(dir)) {
        skipped++
        continue
      }
      names = fs.readdirSync(dir)
    } catch {
      skipped++
      continue
    }
    for (const name of names) {
      if (count++ % 512 === 0) progress(count, 0, 'Measuring')
      if (items.length >= limit) break
      if (/^(\.floppy-|.*\.floppykit$|.*\.part$|.*\.crdownload$)/i.test(name)) {
        skipped++
        continue
      }
      const path = p.join(dir, name)
      let s
      try {
        s = fs.lstatSync(path, { bigint: true })
      } catch {
        skipped++
        continue
      }
      if (s.dev !== dev || s.isSymbolicLink()) {
        skipped++
        continue
      }
      let g = group
      if (disk) {
        const match = [
          [
            /^(Windows|ProgramData|System Volume Information|pagefile.sys|hiberfil.sys)$/i,
            'System & Library',
          ],
          [/^Program Files( \(x86\))?$/i, 'Applications'],
          [/^\$Recycle.Bin$/i, 'Recycle Bin'],
          [/^Users$/i, 'Home files'],
          [/^AppData$/i, 'App data'],
          [/^Packages$/i, 'App containers'],
          [/^(temp|cache|caches)$/i, 'Caches & temp'],
          [/^(music|videos|pictures)$/i, 'Media'],
          [/^(node_modules|\.git|\.cargo|source|projects|developer|repos)$/i, 'Developer'],
        ].find(([re]) => re.test(name))
        g = match?.[1] || g || 'Other'
      }
      if (s.isDirectory()) {
        if (!includeSync && /^(onedrive($| - )|dropbox$|google drive$|icloud drive$)/i.test(name)) {
          skipped++
          continue
        }
        if (!shallow) stack.push([path, g])
        continue
      }
      if (!s.isFile() || (s.nlink > 1 && seen.has(s.ino))) continue
      if (s.nlink > 1) seen.add(s.ino)
      const bytes = s.blocks ? Number(s.blocks) * 512 : Number(s.size)
      total += bytes
      if (!disk) items.push(info(path, s))
      const key = shallow && dir === root ? path : dir
      if (!folders.has(key))
        folders.set(key, {
          path: key,
          name: p.basename(key),
          size: 0,
          folder: !(shallow && dir === root),
          group: g,
        })
      folders.get(key).size += bytes
      if (disk) groups[g] = (groups[g] || 0) + bytes
    }
  }
  return {
    root,
    items,
    folders: [...folders.values()].sort((a, b) => b.size - a.size),
    groups,
    total,
    skipped,
  }
}
module.exports = {
  uid,
  block,
  check,
  safe,
  ordinary,
  child,
  free,
  stamp,
  reviewedFile,
  read,
  write,
  digest,
  publish,
  staged,
  copy,
  move,
  info,
  scan,
}
