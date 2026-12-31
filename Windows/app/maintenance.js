const p = require('node:path'),
  fs = require('node:fs')
const { uid, info, digest, check, ordinary, reviewedFile, staged, write, free } = require('./files')
const { protect } = require('./scope')
// The only allowed startup edit is to relocate an existing current-user shortcut.
// The shell target is never executed or reconstructed.
function startup({ db, root, directory, owner, move }) {
  const store = p.join(root, 'Disabled startup')
  async function validate(path, identity, hash) {
    ordinary(path)
    check(
      p.extname(path).toLowerCase() === '.lnk' && identity && hash && !fs.lstatSync(path).isSymbolicLink()
    )
    reviewedFile(path, identity)
    check(await owner(path), 'Only current-user shortcuts can be changed.')
    check(digest(path) === hash, 'Shortcut changed since review.')
    reviewedFile(path, identity)
  }
  return async ({ action, id, identity, hash }) => {
    const folder = await directory()
    protect(folder, db, root)
    if (action === 'list') {
      const items = []
      for (const e of fs.readdirSync(folder, { withFileTypes: true })) {
        if (!e.isFile() || !/\.lnk$/i.test(e.name)) continue
        const file = p.join(folder, e.name)
        const x = info(file)
        if (x.linked || x.size > 1024 * 1024) continue
        protect(file, db, root)
        items.push({ name: e.name, identity: x.identity, hash: digest(file) })
      }
      return {
        folder,
        items,
        disabled: db
          .list('startup')
          .filter((x) => x.folder === folder)
          .map((x) => ({ ...x, missing: !fs.existsSync(x.target) })),
      }
    }
    check(['disable', 'restore'].includes(action))
    if (!fs.existsSync(store)) fs.mkdirSync(store, { mode: 0o700 })
    ordinary(store)
    let j = db.get('startup', id)
    if (action === 'disable') {
      check(typeof id === 'string' && p.basename(id) === id && !id.includes(':'))
      const source = p.join(folder, id)
      protect(source, db, root)
      await validate(source, identity, hash)
      const key = uid()
      j = {
        id: key,
        folder,
        name: id,
        source,
        target: p.join(store, key + '.lnk'),
        identity,
        hash,
        time: Date.now(),
      }
      db.put('startup', j)
    }
    check(
      j &&
        j.folder === folder &&
        p.dirname(j.target) === store &&
        p.dirname(j.source) === folder &&
        p.basename(j.source) === j.name
    )
    const [from, to] = action === 'disable' ? [j.source, j.target] : [j.target, j.source]
    await validate(from, j.identity, j.hash)
    check(!fs.existsSync(to), 'Destination occupied. Both shortcuts kept.')
    await move(from, to, j.hash)
    await validate(to, j.identity, j.hash)
    db.atomic(() => {
      if (action === 'restore') db.drop('startup', j.id)
      db.put('activity', {
        id: uid(),
        time: Date.now(),
        type: action === 'restore' ? 'Startup restored' : 'Startup disabled',
        source: from,
        target: to,
        hash: j.hash,
      })
    })
  }
}
function dockerRows(data) {
  const rows = []
  for (const [key, kind] of [
    ['Containers', 'Container'],
    ['Images', 'Image'],
    ['Volumes', 'Volume'],
    ['BuildCache', 'Build cache'],
  ]) {
    for (const x of data[key] || []) {
      const size = x.Size ?? x.SizeRw ?? x.UsageData?.Size
      rows.push({
        kind,
        name: String(x.Name || x.Names?.[0] || x.RepoTags?.[0] || x.ID || 'Unknown').slice(0, 160),
        status: x.State || (x.InUse ? 'In use' : x.Containers > 0 ? 'Referenced' : 'Inspect in Docker'),
        size: Number.isSafeInteger(size) && size >= 0 ? size : null,
      })
    }
  }
  return rows
}
function docker() {
  return new Promise((resolve, reject) => {
    const fail = () =>
      reject(Error('Docker inventory unavailable. Check Docker Desktop and local engine access.'))
    const req = require('node:http').get(
      { socketPath: '\\\\.\\pipe\\docker_engine', path: '/system/df', agent: false, timeout: 15000 },
      (res) => {
        const chunks = []
        let total = 0
        res.on('error', fail)
        res.on('data', (d) => {
          if ((total += d.length) > 8 * 1024 * 1024) res.destroy(Error('Inventory too large'))
          else chunks.push(d)
        })
        res.on('end', () => {
          try {
            check(res.statusCode === 200)
            resolve(dockerRows(JSON.parse(Buffer.concat(chunks))))
          } catch {
            fail()
          }
        })
      }
    )
    req.on('timeout', () => req.destroy(Error('Timeout')))
    req.on('error', fail)
  })
}
// Export counts only. No matched text, snippets, paths, extensions or hashes.
function audit(text) {
  const patterns = [
    ['Credential labels', /\b(?:password|passwd|token|secret|api[_-]?key|authorization)\b["'\s]*[:=]/gi],
    ['Access tokens', /\b(?:sk-|ghp_|github_pat_|xox[baprs]-)[A-Za-z0-9_-]{10,}/g],
    ['Private key headers', /-----BEGIN [A-Z ]*PRIVATE KEY-----/g],
    ['Email addresses', /[\w.+%-]{1,100}@[\w.-]{1,250}\.[a-z]{2,24}/gi],
  ]
  return (
    'Local history review\n' +
    patterns.map(([name, re]) => name + ' · ' + (text.match(re)?.length || 0)).join('\n')
  )
}
function reviewHistory({ db, root, path, identity, folder, preview }) {
  protect(path, db, root)
  const x = info(path)
  check(
    x.size <= 4 * 1024 * 1024 && identity && ['log', 'md', 'txt', 'json', 'jsonl'].includes(x.ext),
    'Choose a text history up to 4 MiB.'
  )
  reviewedFile(path, identity)
  const report = audit(fs.readFileSync(path, 'utf8'))
  reviewedFile(path, identity)
  if (!folder) return report
  check(report === preview, 'Review the updated report before saving.')
  protect(folder, db, root)
  const bytes = Buffer.from(report)
  return staged(
    free(p.join(folder, 'History review.txt')),
    (fd) => write(fd, bytes),
    require('node:crypto').hash('sha256', bytes)
  )
}
module.exports = { startup, dockerRows, docker, audit, reviewHistory }
