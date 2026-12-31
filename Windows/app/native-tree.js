// A durable queue of provider-relative paths. Each listing is consumed once.
// Refresh is additive. Missing objects never authorize a deletion on either side.
const { check, safe, uid } = require('./files')
const crypto = require('node:crypto'),
  path = require('node:path').posix
const hash = (...args) => crypto.hash('sha256', JSON.stringify(args))
const supported = (name) =>
  /\.(pdf|txt|csv|md|json|rtf|odt|ods|odp|docx|xlsx|pptx|jpg|jpeg|png|gif|webp|heic|mp4|mkv|mov|webm|wav|flac|mp3|m4a|zip|7z|tar|gz)$/i.test(
    name
  )
const relative = (name) => {
  check(
    typeof name === 'string' && name && name.length <= 3000 && name.split('/').length <= 48,
    'Invalid relative path.'
  )
  return name.split('/').map(safe).join('/')
}
function trees({ db, run, range, inspect, account, network, notify }) {
  const list = (r) => db.list('nativeTrees').filter((x) => x.route === r.key)
  const work = (tree, index) => tree.scan + '-' + index
  const save = (t) => db.put('nativeTrees', t)
  function begin(r, dir) {
    if (dir !== '') relative(dir)
    const id = hash(r.key, dir)
    const prev = db.get('nativeTrees', id)
    check(!prev || ['Complete', 'Stopped'].includes(prev.phase), 'This folder is already linked.')
    const tree = {
      id,
      dir,
      route: r.key,
      scan: uid(),
      phase: 'Scanning',
      position: 0,
      total: 1,
      added: 0,
      skipped: 0,
      checked: 0,
      issues: [],
      started: Date.now(),
    }
    db.atomic(() => {
      db.put('treeQueue', { id: work(tree, 0), dir, isDirectory: true })
      save(tree)
    })
    return tree
  }
  function control(r, id, op) {
    const t = db.get('nativeTrees', id)
    check(t && t.route === r.key)
    if (op === 'unlink') {
      db.atomic(() => {
        for (let i = t.position; i < t.total; i++) db.drop('treeQueue', work(t, i))
        db.drop('nativeTrees', id)
      })
      return
    }
    if (op === 'scan' && t.phase === 'Complete') return begin(r, t.dir)
    check(['Paused', 'Scanning', 'Waiting'].includes(t.phase))
    save({ ...t, phase: op === 'pauseTree' ? 'Paused' : 'Scanning', error: null, failures: 0 })
  }
  const { fold: keyOf } = require('./native-index')
  async function step(r, shouldStop) {
    const t = list(r)
      .reverse()
      .find(
        (t) => t.phase === 'Scanning' || (['Waiting', 'Complete'].includes(t.phase) && t.next <= Date.now())
      )
    if (!t) return false
    if (t.phase === 'Complete') {
      begin(r, t.dir)
      return true
    }
    const { names, paths } = db.native(r.key)
    const issue = (name, why) => {
      t.skipped++
      if (t.issues.length < 20) t.issues.push({ path: name, why })
    }
    let until = Date.now() + 2000
    try {
      for (let i = 0; i < 20 && Date.now() < until && t.position < t.total; i++) {
        if (shouldStop()) {
          t.phase = 'Paused'
          save(t)
          return true
        }
        await network()
        const a = account(r)
        const item = db.get('treeQueue', work(t, t.position))
        check(item, 'Folder checkpoint unavailable. Unlink and start again.')
        const pending = []
        if (item.isDirectory) {
          const rows = JSON.parse(
            await run(
              ['floppy-tree', a.id + ':', '--retries', '1', '--low-level-retries', '1'],
              [],
              JSON.stringify({ Dir: item.dir, Subject: r.subject })
            )
          )
          check(
            Array.isArray(rows) && rows.length <= 20000 && t.total + rows.length <= 100001,
            'Link a smaller folder.'
          )
          account(r)
          const duplicates = new Map()
          for (const row of rows) duplicates.set(keyOf(row.Name), (duplicates.get(keyOf(row.Name)) || 0) + 1)
          for (const row of rows) {
            const rel = item.dir ? item.dir + '/' + row.Name : row.Name
            try {
              safe(row.Name)
              relative(rel)
            } catch {
              issue(rel, 'Invalid Windows path')
              continue
            }
            if (duplicates.get(keyOf(row.Name)) !== 1) {
              issue(rel, 'Ambiguous name')
              continue
            }
            if (!row.IsDir && (!supported(row.Name) || !(row.Size > 0))) {
              issue(rel, 'Empty or unsupported')
              continue
            }
            if (!item.dir && row.Name === 'Floppy Archive') {
              issue(rel, 'Reserved for version history')
              continue
            }
            pending.push({ dir: rel, isDirectory: row.IsDir === true })
          }
        } else {
          const path = item.dir
          const meta = await range(r, { path })
          account(r)
          const origin = hash(path, meta.version)
          if (!paths.has(origin)) {
            let name = path
            const id = hash(r.key, path, meta.version)
            if (names.has(keyOf(name)) && names.get(keyOf(name)) !== id) {
              const ext = pathModuleExt(path)
              name = path.slice(0, -ext.length) + ' (cloud ' + meta.version.slice(0, 10) + ')' + ext
            }
            if (names.has(keyOf(name)) && names.get(keyOf(name)) !== id) {
              issue(path, 'Name collision')
            } else {
              relative(name)
              const rec =
                db.get('nativeFiles', id) ||
                db.put('nativeFiles', {
                  id,
                  route: r.key,
                  name,
                  path,
                  ...meta,
                  tree: t.id,
                  clean: false,
                  creating: true,
                })
              const mapped = await inspect(rec, 'add')
              db.put('nativeFiles', { ...mapped, creating: false })
              names.set(keyOf(name), id)
              paths.add(origin)
              t.added++
            }
          } else {
            const id = hash(r.key, path, meta.version)
            const rec = db.get('nativeFiles', id)
            if (rec?.creating) {
              const mapped = await inspect(rec, 'add')
              db.put('nativeFiles', { ...mapped, creating: false })
              t.added++
            }
          }
          t.checked++
        }
        db.atomic(() => {
          for (const q of pending) db.put('treeQueue', { ...q, id: work(t, t.total++) })
          db.drop('treeQueue', item.id)
          t.position++
          t.failures = 0
          t.error = null
          t.phase = t.position === t.total ? 'Complete' : 'Scanning'
          t.next = Date.now() + 15 * 60000
          save(t)
        })
      }
    } catch (error) {
      const latest = db.get('nativeTrees', t.id)
      const n = (latest.failures || 0) + 1
      save({
        ...latest,
        phase: shouldStop() || n >= 4 ? 'Paused' : 'Waiting',
        next: Date.now() + 10000 * 2 ** Math.min(n, 5),
        failures: n,
        error: error.message,
      })
    }
    notify()
    return true
  }
  function skip(r, id) {
    const t = db.get('nativeTrees', id)
    check(t?.route === r.key && t.phase === 'Paused' && t.error)
    const item = db.get('treeQueue', work(t, t.position))
    check(item)
    db.atomic(() => {
      if (t.issues.length < 20) t.issues.push({ path: item.dir, why: t.error })
      t.skipped++
      db.drop('treeQueue', item.id)
      t.position++
      save({
        ...t,
        phase: t.position === t.total ? 'Complete' : 'Scanning',
        next: Date.now() + 900000,
        error: null,
        failures: 0,
      })
    })
  }
  return { begin, list, control, step, skip }
}
const pathModuleExt = path.extname
module.exports = { trees, relative, supported }
