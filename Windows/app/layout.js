// Limit backup material to display scalars. Don't store user IDs, extension
// settings, paths or unrelated preference values in a layout snapshot.
const fs = require('fs'),
  p = require('path'),
  cp = require('child_process')
const { check, stamp, ordinary, uid } = require('./files')
const allowed = [
  'editor.fontSize',
  'editor.lineHeight',
  'editor.tabSize',
  'editor.insertSpaces',
  'editor.minimap.enabled',
  'window.zoomLevel',
  'workbench.statusBar.visible',
  'breadcrumbs.enabled',
  'editor.folding',
  'editor.renderControlCharacters',
]
function filtered(data) {
  return Object.fromEntries(
    Object.entries(data).filter(
      ([k, v]) =>
        allowed.includes(k) && (typeof v === 'boolean' || (Number.isFinite(v) && v >= -10 && v <= 16384))
    )
  )
}
function retained(items) {
  const days = new Set(),
    weeks = new Set(),
    keep = new Set()
  for (const item of [...items].sort((a, b) => b.created - a.created)) {
    const day = Math.floor((item.created + 978307200) / 86400),
      week = Math.floor((day + 3) / 7)
    if (days.size < 7 && !days.has(day)) {
      days.add(day)
      keep.add(item.id)
    } else if (weeks.size < 4 && !weeks.has(week)) {
      weeks.add(week)
      keep.add(item.id)
    }
  }
  return keep
}
function layout(vault, app, method, id) {
  check(['Code', 'Cursor'].includes(app))
  const path = p.join(process.env.APPDATA, app, 'User', 'settings.json')
  const file = 'Floppy Settings/' + app + '.json',
    rollback = 'Floppy Settings/' + app + ' rollback.json'
  const versions = vault
    .refresh()
    .filter((x) => [file, rollback].includes(x.path) && !x.deleted)
    .reverse()
  if (method === 'list') return versions
  if (process.platform === 'win32') {
    const running = cp.execFileSync(
      p.join(process.env.SystemRoot, 'System32', 'tasklist.exe'),
      ['/FI', 'IMAGENAME eq ' + app + '.exe', '/NH'],
      { windowsHide: true, encoding: 'utf8' }
    )
    check(
      !running.toLowerCase().includes(app.toLowerCase() + '.exe'),
      'Close ' + app + ' before backing up or restoring settings.'
    )
  }
  ordinary(path)
  const identity = stamp(path)
  check(fs.statSync(path).size < 4 * 1024 * 1024)
  const current = JSON.parse(fs.readFileSync(path, 'utf8')),
    values = filtered(current)
  check(Object.keys(values).length, 'No supported layout settings were found.')
  const record = (name) => vault.record(Buffer.from(JSON.stringify(values)), name)
  if (method === 'save') {
    record(file)
    const history = vault.items.filter((x) => x.path === file && !x.deleted),
      keep = retained(history)
    for (const item of history) if (!keep.has(item.id)) vault.update(item.id, 'delete')
    return
  }
  const version = versions.find((x) => x.id === id)
  check(version)
  const incoming = filtered(JSON.parse(vault.read(id, 65536)))
  const changes = Object.keys(incoming)
    .filter((k) => Object.hasOwn(values, k) && incoming[k] !== values[k])
    .map((k) => ({ key: k, from: values[k], to: incoming[k] }))
  if (method === 'preview') return changes
  check(method === 'apply' && changes.length)
  record(rollback)
  for (const change of changes) current[change.key] = change.to
  const tmp = p.join(p.dirname(path), uid() + '.part')
  fs.writeFileSync(tmp, JSON.stringify(current, null, 2), { flag: 'wx', mode: 0o600, flush: true })
  try {
    check(stamp(path) === identity)
    fs.renameSync(tmp, path)
  } finally {
    if (fs.existsSync(tmp)) fs.unlinkSync(tmp)
  }
}
module.exports = { layout, retained, filtered }
