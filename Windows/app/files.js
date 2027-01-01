// Synchronous file operations run on a worker, never on the renderer thread.
const fs = require('node:fs'),
  p = require('node:path'),
  crypto = require('node:crypto')
const native = require('./native')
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
function equalBytes(a, b, progress = () => {}) {
  const size = fs.statSync(a).size
  if (fs.statSync(b).size !== size) return false
  const first = fs.openSync(a, 'r')
  try {
    const second = fs.openSync(b, 'r')
    try {
      for (let i = 0; i < size; i += block) {
        progress(i, size, 'Comparing bytes')
        const n = Math.min(size - i, block)
        if (!read(first, n).equals(read(second, n))) return false
      }
      return true
    } finally {
      fs.closeSync(second)
    }
  } finally {
    fs.closeSync(first)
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
  Audio: 'aac wav flac mp3 m4a ogg opus aiff aif',
  Archives: 'zip rar gz 7z tar',
  Installers: 'exe msi msix dmg pkg iso',
  Code: 'js ts jsx tsx css html go swift py cs cpp java rs',
}
function info(path, s = fs.lstatSync(path, { bigint: true }), allocated = native.allocation(path, s)) {
  const name = p.basename(path),
    ext = p.extname(name).slice(1).toLowerCase()
  return {
    path,
    name,
    ext,
    identity: stamp(path, s),
    linked: s.nlink > 1,
    size: Number(s.size),
    allocated: allocated ?? Number(s.size),
    allocationKnown: allocated !== null,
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
    meter,
    personal = false,
    first,
    exclude = [],
  } = {}
) {
  if (!includeSync) check(native.local(root), 'Choose a local folder.')
  ordinary(root)
  const home = require('os').homedir()
  const profiles = process.platform === 'win32' ? p.dirname(home).toLowerCase() : null
  if (profiles && !includeSync && root.toLowerCase().startsWith(profiles + p.sep))
    check(require('./scope').inside(root, home), 'Other user profiles are excluded.')
  const excluded = new Set(exclude.map((x) => p.resolve(x).toLowerCase()))
  if (
    !includeSync &&
    ((p.dirname(root) !== root && native.blocked(root)) ||
      /(?:^|[\\/])(onedrive(?: - [^\\/]*)?|dropbox|pcloud(?: drive| sync)?|drime(?: drive| sync)?|google drive|icloud drive)(?:[\\/]|$)/i.test(
        root
      ))
  )
    throw Error('Choose a local folder outside managed storage.')
  const seen = new Set(),
    items = [],
    folders = new Map(),
    stack = [[root, null, true]],
    groups = {},
    dev = fs.statSync(root, { bigint: true }).dev
  let skipped = 0,
    total = 0,
    count = 0
  let branches = 0,
    started = 0,
    logical = 0,
    last = 0
  const report = (finished = false) => {
    if (!meter) return
    const now = Date.now()
    if (!finished && now - last < 160) return
    last = now
    meter({
      files: items.length,
      bytes: logical,
      skipped,
      fraction: finished ? 1 : branches ? Math.min(0.99, started / branches) : 0,
    })
  }
  while (stack.length && items.length < limit) {
    const [dir, group, top] = stack.pop()
    if (!dir) {
      started++
      continue
    }
    if (meter) report()
    let names
    try {
      if (fs.existsSync(p.join(dir, 'Floppy.v1')) || excluded.has(p.resolve(dir).toLowerCase())) {
        skipped++
        continue
      }
      names = fs.readdirSync(dir)
    } catch {
      skipped++
      continue
    }
    if (top) branches = names.length
    for (const name of names) {
      if (meter && count % 32 === 0) report()
      if (top) started++
      if (
        personal &&
        /^(?:AppData|Applications|node_modules|vendor|venv|__pycache__|NTUSER\..*|\..*)$/i.test(name)
      ) {
        skipped++
        continue
      }
      if (count++ % 512 === 0) progress(count, 0, 'Measuring')
      if (items.length >= limit) break
      if (/^(\.floppy-|.*\.floppykit$|.*\.part$|.*\.crdownload$)/i.test(name)) {
        skipped++
        continue
      }
      const path = p.join(dir, name)
      if (!includeSync && dir.toLowerCase() === profiles && path.toLowerCase() !== home.toLowerCase()) {
        skipped++
        continue
      }
      if (excluded.has(path.toLowerCase()) || (!includeSync && native.blocked(path))) {
        skipped++
        continue
      }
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
        // A top-level directory earns its share only after its subtree.
        if (!shallow) {
          if (top) started--
          if (meter && top && names.length > 1) stack.push([null])
          stack.push([path, g, top && names.length === 1])
        }
        continue
      }
      if (!s.isFile() || (s.nlink > 1 && seen.has(s.ino))) continue
      if (s.nlink > 1) seen.add(s.ino)
      const allocated = includeSync && process.platform === 'win32' ? null : native.allocation(path, s),
        bytes = allocated ?? Number(s.size)
      total += bytes
      if (!disk) {
        logical += Number(s.size)
        items.push(info(path, s, allocated))
        if (items.length === 32 && first) first(items)
      }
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
  report(true)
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
  equalBytes,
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
