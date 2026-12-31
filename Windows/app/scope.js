const fs = require('fs'),
  p = require('path'),
  os = require('os')
const { check, ordinary, reviewedFile, info } = require('./files')
const native = require('./native')
const plan = require('./space-plan')
function inside(path, root) {
  const rel = p.relative(root, path)
  return rel !== '..' && !rel.startsWith('..' + p.sep) && !p.isAbsolute(rel)
}
function permitted(path, db) {
  const excluded = db.get('settings', 'user')?.exclude || []
  return (
    !excluded.some((root) => inside(path, root)) &&
    !db.list('locations').some((x) => ['Sync', 'Vault'].includes(x.type) && inside(path, x.path))
  )
}
function protect(path, db, root) {
  check(
    p.isAbsolute(path) &&
      p.resolve(path) === path &&
      native.local(path) &&
      !inside(path, root) &&
      permitted(path, db),
    'Outside the permitted local scope.'
  )
  if (process.platform === 'win32') {
    const users = p.dirname(os.homedir())
    check(!inside(path, users) || inside(path, os.homedir()), 'Keep other profiles private.')
    for (const dir of [
      process.env.SystemRoot,
      process.env.ProgramFiles,
      process.env['ProgramFiles(x86)'],
      process.env.ProgramData,
    ])
      if (dir) check(!inside(path, dir), 'Windows manages this path.')
    check(
      !/[:]/.test(path.slice(2)) &&
        !/[\\/](?:onedrive(?: - [^\\/]*)?|dropbox|pcloud(?: drive| sync)?|drime(?: drive| sync)?|icloud drive|google drive|\$recycle.bin)(?:[\\/]|$)/i.test(
          path
        ),
      'Keep managed files in place.'
    )
    for (let d = path; p.dirname(d) !== d; d = p.dirname(d))
      check(!native.blocked(d), 'Reparse, encrypted, offline or protected path.')
  }
  ordinary(path)
}
function placement(x, db, root) {
  protect(x.path, db, root)
  reviewedFile(x.path, x.identity)
  const file = info(x.path)
  const name = p.basename(x.path)
  for (const marker of new Set(['~$' + name, '~$' + name.slice(2), '.~lock.' + name + '#'])) {
    check(!fs.existsSync(p.join(p.dirname(x.path), marker)), 'Close the document before planning a copy.')
  }
  check(
    !native.blocked(x.path, true) && plan.local(file, db.list('locations'), db.list('accounts')),
    'Keep this file local.'
  )
  check(
    !db
      .list('keepers')
      .some((k) => k.identity === file.identity || k.path.toLowerCase() === x.path.toLowerCase()) &&
      !db
        .list('activity')
        .some((j) => j.type === 'Offline' && !j.removed && j.source?.toLowerCase() === x.path.toLowerCase()),
    'Pinned or protected by a keeper.'
  )
  for (let dir = p.dirname(x.path); p.dirname(dir) !== dir; dir = p.dirname(dir))
    check(
      ![
        '.git',
        'package.json',
        'Cargo.toml',
        'pyproject.toml',
        'go.mod',
        'go.work',
        'pom.xml',
        'build.gradle',
        'build.gradle.kts',
        'Gemfile',
        'composer.json',
        'requirements.txt',
        'Pipfile',
        'global.json',
        'Directory.Build.props',
        '.vs',
        '.idea',
        '.svn',
        '.hg',
        'Package.swift',
        'pubspec.yaml',
        'mix.exs',
        'CMakeLists.txt',
      ].some((name) => fs.existsSync(p.join(dir, name))),
      'Keep active projects here.'
    )
  const s = fs.statSync(ordinary(p.dirname(x.path)), { bigint: true })
  const parent = [s.dev, s.ino].join(':')
  check(!x.parent || x.parent === parent, 'Source folder changed. Review again.')
  return { ...file, parent, volume: native.volume(x.path) }
}
module.exports = { protect, inside, permitted, placement }
