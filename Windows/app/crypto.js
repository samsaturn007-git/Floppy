// Wire formats shared with Sources/Core/{Vault,EncryptedShare,FileShare}.swift.
const fs = require('node:fs'),
  p = require('node:path'),
  c = require('node:crypto')
const {
  check,
  uid,
  block,
  safe,
  ordinary,
  child,
  free,
  stamp,
  read,
  write,
  staged,
  digest,
} = require('./files')
const random = () => c.randomBytes(32),
  encode = (b) => b.toString('base64'),
  now = () => Date.now() / 1000 - 978307200
function key(s) {
  const b = Buffer.from(s, 'base64')
  check(b.length === 32 && encode(b) === s, 'Invalid key.')
  return b
}
function seal(data, k, context) {
  const iv = c.randomBytes(12),
    cipher = c.createCipheriv('aes-256-gcm', k, iv)
  cipher.setAAD(Buffer.from(context))
  return Buffer.concat([iv, cipher.update(data), cipher.final(), cipher.getAuthTag()])
}
function open(box, k, context) {
  const cipher = c.createDecipheriv('aes-256-gcm', k, box.subarray(0, 12))
  cipher.setAuthTag(box.subarray(-16))
  cipher.setAAD(Buffer.from(context))
  try {
    return Buffer.concat([cipher.update(box.subarray(12, -16)), cipher.final()])
  } catch {
    throw Error('Wrong key or damaged data. Authentication failed.')
  }
}
function input(path, fn) {
  const before = stamp(path),
    fd = fs.openSync(path, 'r')
  try {
    const result = fn(fd, fs.fstatSync(fd).size)
    check(before === stamp(path))
    return result
  } finally {
    fs.closeSync(fd)
  }
}
function shareName(s) {
  check(!s.startsWith('.') && !/\.floppykit$/i.test(s), 'Choose a non-hidden file outside your recovery kit.')
  return safe(s)
}
function send(path, folder, progress = () => {}) {
  ordinary(path)
  ordinary(folder)
  const name = Buffer.from(shareName(p.basename(path))),
    k = random(),
    target = p.join(folder, uid() + '.floppyshare')
  const hash = c.createHash('sha256')
  staged(target, (out) =>
    input(path, (fd, n) => {
      check(n <= 4096 * block, 'Maximum file size is 4 GiB.')
      const put = (b) => {
        write(out, b)
        hash.update(b)
      }
      const header = 'Floppy.Share.v' + (n <= 32 * block ? 1 : 2) + '\n'
      put(Buffer.from(header))
      if (n <= 32 * block) return put(seal(Buffer.concat([name, Buffer.alloc(1), read(fd, n)]), k, header))
      const size = Buffer.alloc(8)
      size.writeBigUInt64BE(BigInt(n))
      put(size)
      const chunk = (data, i) => put(seal(data, k, header + n + ':' + i))
      const padded = Buffer.alloc(256)
      name.copy(padded)
      chunk(padded, -1)
      for (let i = 0; i < n; i += block) {
        progress(i, n, 'Encrypting')
        chunk(read(fd, Math.min(block, n - i)), i / block)
      }
    })
  )
  check(hash.digest('hex') === digest(target))
  return { target, code: encode(k) }
}
function receive(path, folder, code, progress = () => {}) {
  ordinary(folder)
  return input(path, (fd, n) => {
    const k = key(code.trim()),
      header = read(fd, 16).toString()
    if (header === 'Floppy.Share.v1\n') {
      check(n <= 32 * block + 512)
      const data = open(read(fd, n - 16), k, header),
        i = data.indexOf(0)
      check(i > 0)
      const name = shareName(data.subarray(0, i).toString()),
        body = data.subarray(i + 1)
      return staged(free(child(folder, name)), (out) => write(out, body), c.hash('sha256', body), true)
    }
    check(header === 'Floppy.Share.v2\n', 'Unknown package.')
    const size = Number(read(fd, 8).readBigUInt64BE())
    check(
      size > 0 && size <= 4096 * block && n === 308 + size + 28 * Math.ceil(size / block),
      'Invalid package length.'
    )
    const chunk = (length, i) => open(read(fd, length + 28), k, header + size + ':' + i)
    const padded = chunk(256, -1),
      i = padded.indexOf(0)
    check(i > 0 && padded.subarray(i).every((x) => !x))
    const target = free(child(folder, shareName(padded.subarray(0, i).toString())))
    const hash = c.createHash('sha256')
    staged(
      target,
      (out) => {
        for (let j = 0; j < size; j += block) {
          progress(j, size, 'Decrypting')
          const data = chunk(Math.min(block, size - j), j / block)
          hash.update(data)
          write(out, data)
        }
      },
      null,
      true
    )
    check(digest(target) === hash.digest('hex'))
    return target
  })
}
class Vault {
  static create(root, file) {
    ordinary(p.dirname(root))
    ordinary(p.dirname(file))
    check(/\.floppykit$/i.test(file), 'Choose a .floppykit filename.')
    const secret = random(),
      master = random(),
      vault = uid()
    fs.mkdirSync(root, { mode: 0o700 })
    const put = (file, data) => fs.writeFileSync(file, data, { flag: 'wx', mode: 0o600, flush: true })
    put(file, JSON.stringify({ vault, secret: encode(secret) }))
    put(p.join(root, 'Floppy.v1'), seal(master, secret, 'key:' + vault))
    put(
      p.join(root, 'catalog-0.gcm'),
      seal(Buffer.from('{"generation":0,"items":[]}'), master, 'index:' + vault + ':0')
    )
    return new Vault(root, file)
  }
  constructor(root, file) {
    check(!fs.lstatSync(root).isSymbolicLink())
    const { secret, vault } = JSON.parse(fs.readFileSync(file, 'utf8'))
    this.id = vault
    this.root = root
    const header = p.join(root, 'Floppy.v1')
    stamp(header)
    this.master = open(fs.readFileSync(header), key(secret), 'key:' + vault)
    this.refresh()
  }
  refresh() {
    const revision = fs
      .readdirSync(this.root)
      .reduce((n, f) => (/^catalog-\d+\.gcm$/.test(f) ? Math.max(n, Number(f.slice(8, -4))) : n), -1)
    check(revision >= (this.revision ?? 0), 'Missing latest catalog.')
    const path = p.join(this.root, 'catalog-' + revision + '.gcm')
    stamp(path)
    const data = JSON.parse(open(fs.readFileSync(path), this.master, 'index:' + this.id + ':' + revision))
    check(data.generation === revision && Array.isArray(data.items))
    this.revision = revision
    this.items = data.items
    return data.items.map(({ key, ...item }) => item)
  }
  commit(items) {
    const generation = this.revision + 1
    const data = seal(
      Buffer.from(JSON.stringify({ generation, items })),
      this.master,
      'index:' + this.id + ':' + generation
    )
    // Concurrent writers race only to create the next revision. Never overwrite it.
    const path = p.join(this.root, 'catalog-' + generation + '.gcm')
    staged(path, (fd) => write(fd, data), c.hash('sha256', data))
    this.refresh()
    if (generation > 1)
      try {
        fs.unlinkSync(p.join(this.root, 'catalog-' + (generation - 2) + '.gcm'))
      } catch {}
  }
  update(id, action) {
    this.refresh()
    const item = this.items.find((x) => x.id === id)
    check(item)
    if (action === 'purge') {
      check(item.deleted)
      this.commit(this.items.filter((x) => x.id !== id))
      fs.unlinkSync(this.object(item))
      return
    }
    this.commit(
      this.items.map((x) => (x.id === id ? { ...x, deleted: action === 'delete' ? now() : undefined } : x))
    )
  }
  object(item) {
    check(/^[\da-f-]{36}$/i.test(item.id))
    return p.join(this.root, item.id)
  }
  context(item, n) {
    return 'file:' + this.id + ':' + item.id + ':' + n + ':' + item.size
  }
  store(path, rel = p.basename(path), progress = () => {}) {
    ordinary(path)
    check(!/\.floppykit$/i.test(path))
    rel.split('/').forEach(safe)
    const k = random(),
      item = {
        id: uid(),
        path: rel,
        key: encode(k),
        created: now(),
        date: fs.statSync(path).mtimeMs / 1000 - 978307200,
      }
    const h = c.createHash('sha256')
    input(path, (fd, n) => {
      item.size = n
      staged(this.object(item), (out) => {
        for (let i = 0; i < n; i += block) {
          progress(i, n, 'Encrypting')
          const data = read(fd, Math.min(n - i, block))
          h.update(data)
          write(out, seal(data, k, this.context(item, i)))
        }
      })
      item.hash = h.digest('hex')
      this.restore(item, null, progress)
    })
    this.refresh()
    this.commit([...this.items, item])
    return item.id
  }
  record(data, path) {
    check(data.length && data.length <= block)
    const k = random(),
      item = {
        id: uid(),
        path,
        size: data.length,
        key: encode(k),
        date: now(),
        created: now(),
        hash: c.hash('sha256', data),
      }
    staged(this.object(item), (out) => write(out, seal(data, k, this.context(item, 0))))
    this.restore(item)
    this.refresh()
    this.commit([...this.items, item])
  }
  read(id, limit) {
    const item = this.items.find((i) => i.id === id)
    check(
      item && !item.deleted && item.size <= limit,
      'File exceeds the preview limit. Export a verified copy instead.'
    )
    const pieces = []
    this.restore(
      item,
      null,
      () => {},
      (part) => pieces.push(part)
    )
    return Buffer.concat(pieces)
  }
  restore(item, folder, progress = () => {}, consume) {
    const stream = (out) =>
      input(this.object(item), (fd, n) => {
        const k = key(item.key),
          h = c.createHash('sha256')
        check(n === item.size + 28 * Math.ceil(item.size / block), 'Incomplete vault object.')
        for (let i = 0; i < item.size; i += block) {
          progress(i, item.size, out == null ? 'Checking' : 'Restoring')
          const data = open(read(fd, Math.min(item.size - i, block) + 28), k, this.context(item, i))
          h.update(data)
          consume?.(data)
          if (out != null) write(out, data)
        }
        check(h.digest('hex') === item.hash, 'Digest mismatch.')
      })
    if (!folder) return stream()
    const target = free(child(folder, item.path))
    staged(target, stream, item.hash)
    fs.utimesSync(target, new Date(), item.date + 978307200)
    return target
  }
}
module.exports = { Vault, send, receive }
