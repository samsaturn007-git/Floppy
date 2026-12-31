const p = require('path'),
  fs = require('fs'),
  os = require('os')
const { check, ordinary, scan } = require('./files')
const { permitted, inside } = require('./scope')
const native = require('./native')
const profiles = [
  'Google/Chrome/User Data',
  'Microsoft/Edge/User Data',
  'BraveSoftware/Brave-Browser/User Data',
  'Vivaldi/User Data',
  'Chromium/User Data',
  'Microsoft/Edge Beta/User Data',
]
function inventory(home = os.homedir(), local = process.env.LOCALAPPDATA) {
  const roots = []
  const add = (path, name, category, owner, review = false) => {
    if (!fs.existsSync(path)) return
    try {
      ordinary(path)
      if (native.local(path) && !native.blocked(path)) roots.push({ path, name, category, owner, review })
    } catch {}
  }
  const folders = (root, pattern) => {
    try {
      return fs
        .readdirSync(ordinary(root), { withFileTypes: true })
        .filter((x) => x.isDirectory() && pattern.test(x.name))
        .map((x) => x.name)
    } catch {
      return []
    }
  }
  for (const [rel, app] of profiles.map((x, i) => [
    x,
    ['chrome', 'msedge', 'brave', 'vivaldi', 'chromium', 'msedge'][i],
  ])) {
    const base = p.join(local, rel)
    for (const profile of folders(base, /^(Default|Profile \d+)$/)) {
      for (const name of ['Cache/Cache_Data', 'Code Cache/js', 'GPUCache'])
        add(p.join(base, profile, name), app + ' · ' + profile + ' · ' + name, 'Browser', app, true)
    }
  }
  for (const app of ['Code', 'Cursor', 'Slack', 'Discord', 'Obsidian', 'Notion', 'Postman', 'Figma']) {
    for (const cache of ['Cache/Cache_Data', 'GPUCache', 'Code Cache/js'])
      add(p.join(home, 'AppData', 'Roaming', app, cache), app + ' · ' + cache, 'Applications', app, true)
  }
  for (const [path, name, category] of [
    [p.join(local, 'CrashDumps'), 'Crash dumps', 'System'],
    [p.join(local, 'Temp'), 'Temporary files', 'System'],
    [p.join(home, 'Downloads'), 'Downloads and installers', 'Personal'],
    [p.join(home, '.bun', 'install', 'cache'), 'Bun downloads', 'Developer'],
    [p.join(home, '.cache', 'uv'), 'uv packages', 'Developer'],
    [p.join(local, 'uv', 'cache'), 'uv cache', 'Developer'],
    [p.join(local, 'deno'), 'Deno cache', 'Developer'],
    [p.join(home, '.konan'), 'Kotlin Native', 'Developer'],
    [p.join(home, '.android', 'avd'), 'Android virtual devices', 'Developer'],
    [p.join(local, 'Microsoft', 'WinGet', 'Packages'), 'WinGet portable packages', 'Developer'],
    [p.join(home, 'scoop', 'cache'), 'Scoop downloads', 'Developer'],
    [p.join(home, '.rustup', 'toolchains'), 'Rust toolchains', 'Developer'],
    [p.join(home, '.nuget', 'packages'), 'NuGet packages', 'Developer'],
    [p.join(home, '.gradle', 'caches'), 'Gradle caches', 'Developer'],
    [p.join(local, 'npm-cache'), 'Node packages', 'Developer'],
    [p.join(local, 'pip', 'Cache'), 'Python packages', 'Developer'],
    [p.join(local, 'Android', 'Sdk'), 'Android SDK', 'Developer'],
    [p.join(local, 'go-build'), 'Go build cache', 'Developer'],
    [p.join(home, 'go', 'pkg', 'mod'), 'Go shared modules', 'Developer'],
    [p.join(local, 'Composer', 'Cache'), 'Composer downloads', 'Developer'],
    [p.join(local, 'Pub', 'Cache'), 'Dart packages', 'Developer'],
    [p.join(home, '.m2', 'repository'), 'Maven artifacts', 'Developer'],
    [p.join(local, 'Yarn', 'Cache'), 'Yarn downloads', 'Developer'],
    [p.join(local, 'pnpm', 'store'), 'Shared pnpm store', 'Developer'],
    [p.join(local, 'JetBrains'), 'JetBrains IDE data', 'Developer'],
    [p.join(home, '.vscode', 'extensions'), 'VS Code extensions', 'Developer'],
    [p.join(home, '.cargo', 'registry'), 'Cargo registry', 'Developer'],
    [p.join(home, '.cache', 'huggingface'), 'Hugging Face models and datasets', 'AI'],
    [p.join(home, '.gemini', 'tmp'), 'Gemini CLI workspace history', 'AI'],
    [p.join(home, 'AppData', 'Roaming', 'Code', 'logs'), 'VS Code logs', 'Applications'],
    [
      p.join(local, 'Microsoft', 'Windows', 'INetCache', 'Content.Outlook'),
      'Downloaded email attachments',
      'Personal',
    ],
    [p.join(local, 'Docker'), 'Docker disks and state', 'Developer'],
    [p.join(local, 'wsl'), 'WSL distributions', 'Developer'],
    [p.join(home, '.ollama', 'models'), 'Offline models', 'AI'],
    [p.join(home, '.codex', 'sessions'), 'Codex conversations', 'AI'],
    [p.join(home, '.claude', 'projects'), 'Claude project history', 'AI'],
    [p.join(local, 'Microsoft', 'Outlook'), 'Mail data', 'Personal'],
    [p.join(home, 'Apple', 'MobileSync', 'Backup'), 'Device backups', 'Personal'],
  ])
    add(path, name, category)
  return roots
}
function product(item) {
  const name = item.name.toLowerCase()
  const products = [
    [/^google chrome$/, /^google (?:llc|inc\.?)$/i, 'chrome'],
    [/^obsidian$/i, /^dynalist inc/i, 'Obsidian'],
    [/^notion$/i, /^notion labs/i, 'Notion'],
    [/^postman$/i, /^postman/i, 'Postman'],
    [/^figma$/i, /^figma/i, 'Figma'],
    [/^brave$/, /^brave software/i, 'brave'],
    [/^microsoft visual studio code(?: \(user\))?$/, /^microsoft corporation$/i, 'Code'],
    [/^cursor(?: \(user\))?$/, /^anysphere/i, 'Cursor'],
    [/^slack$/, /^slack technologies/i, 'Slack'],
    [/^discord$/, /^discord inc/i, 'Discord'],
  ]
  const match = products.find(([pattern, vendor]) => pattern.test(name) && vendor.test(item.publisher || ''))
  return match
}
function applicationRoots(item, roots) {
  const owner = product(item)?.[2]
  return owner ? roots.filter((x) => x.review && x.owner === owner) : []
}

// Only known products with a dedicated cache layout can be matched. Never
// derive deletion paths from arbitrary installer names or a publisher label.
function residual(item, apps, processes) {
  if (!Array.isArray(apps) || !apps.length || !Array.isArray(processes))
    return { reason: 'Installed applications or running processes unavailable. Keep all files.' }
  const name = item.name.toLowerCase()
  if (apps.some((x) => x.name.toLowerCase() === name))
    return { reason: 'Still registered. Complete removal in Windows first.' }
  const match = product(item)
  if (!match)
    return { reason: 'Registration gone. No dedicated cache known. Keep shared folders and settings.' }
  const owner = match[2]
  if (
    apps.some(
      (x) =>
        x.publisher?.toLowerCase() === item.publisher.toLowerCase() ||
        x.name.toLowerCase().includes(owner.toLowerCase())
    )
  )
    return { reason: 'A related installation remains. Keep shared vendor data.' }
  if (processes.some((x) => x.toLowerCase() === owner.toLowerCase()))
    return { reason: 'A related process is still running. Keep its files.' }
  return {
    owner,
    reason:
      'Registration gone and process closed. Only dedicated cache folders are shown. Settings, accounts and shared data are excluded.',
  }
}
function decision(entry, processes, permission = true) {
  if (!permission) return 'Excluded'
  if (!entry.review) return 'Inspect only · may contain shared or irreplaceable data'
  if (!Array.isArray(processes)) return 'Running status unknown'
  if (processes.some((n) => n.toLowerCase() === entry.owner.toLowerCase()))
    return 'Close ' + entry.owner + ' before review'
  return 'Review cache'
}
function inspect({ roots, processes, level, db, progress }) {
  const items = []
  for (const entry of roots) {
    progress()
    if ((level === 'Narrow' && entry.category !== 'Browser') || (level === 'Standard' && !entry.review))
      continue
    const status = decision(entry, processes, permitted(entry.path, db))
    if (status === 'Excluded') continue
    try {
      const result = scan(entry.path, {
        disk: true,
        exclude: db.get('settings', 'user')?.exclude || [],
        progress,
      })
      items.push({ ...entry, status, bytes: result.total, skipped: result.skipped })
    } catch (e) {
      progress()
      items.push({ ...entry, status: 'Unmeasured', bytes: null })
    }
  }
  return items
}
function cacheFiles(entry, db, progress) {
  const excluded = db.get('settings', 'user')?.exclude || []
  check(entry.review && permitted(entry.path, db) && !native.blocked(entry.path))
  return scan(entry.path, { progress, exclude: excluded })
    .items.filter(
      (x) =>
        !x.linked &&
        Date.now() - x.modified > 7 * 864e5 &&
        /^(?:[0-9a-f]{8,64}(?:_[0-9]+)?|f_[0-9a-f]+|data_[0-9]+)$/i.test(x.name) &&
        !native.blocked(x.path)
    )
    .slice(0, 100)
}
function project(dir, processes) {
  ordinary(dir)
  const blocked = (msg) => ({ eligible: false, reason: msg })
  const entries = fs.readdirSync(dir, { withFileTypes: true })
  const names = entries.filter((e) => e.isFile()).map((x) => x.name)
  const ecosystems = [
    [
      'Node',
      /^package\.json$/,
      ['package-lock.json', 'yarn.lock', 'pnpm-lock.yaml', 'bun.lock', 'bun.lockb'],
      'node_modules',
    ],
    ['Deno', /^deno\.jsonc?$/, ['deno.lock'], 'deno cache'],
    ['Terraform', /^main\.tf$/, ['.terraform.lock.hcl'], '.terraform'],
    ['Conan', /^conanfile\.(py|txt)$/, ['conan.lock'], 'build'],
    ['Python', /^pyproject\.toml$/, ['poetry.lock', 'uv.lock', 'pdm.lock'], '.venv'],
    ['Python', /^Pipfile$/, ['Pipfile.lock'], '.venv'],
    ['Go', /^go\.mod$/, ['go.sum'], 'module cache and vendor directory'],
    ['Swift', /^Package\.swift$/, ['Package.resolved'], '.build'],
    ['PHP', /^composer\.json$/, ['composer.lock'], 'vendor'],
    ['Dart', /^pubspec\.yaml$/, ['pubspec.lock'], '.dart_tool and build'],
    ['Elixir', /^mix\.exs$/, ['mix.lock'], '_build and deps'],
    ['Rust', /^Cargo\.toml$/, ['Cargo.lock'], 'target'],
    ['Gradle', /^build\.gradle(\.kts)?$/, ['gradle.lockfile'], 'build'],
    ['.NET', /\.(cs|fs|vb)proj$/i, ['packages.lock.json'], 'bin and obj'],
    ['Ruby', /^Gemfile$/, ['Gemfile.lock'], 'vendor/bundle'],
  ]
  const found = ecosystems.filter(([, pattern]) => names.some((name) => pattern.test(name)))
  if (found.length !== 1)
    return blocked('Missing or ambiguous project manifest. Keep shared dependencies in place.')
  const [tool, pattern, locks, generated] = found[0]
  const manifests = names.filter((name) => pattern.test(name))
  const candidates = locks.filter((name) => names.includes(name))
  if (candidates.length !== 1 || manifests.length !== 1)
    return blocked('Missing or ambiguous dependency lock or project manifest.')
  const lock = candidates[0]
  for (const name of [lock, manifests[0]]) {
    const file = p.join(dir, name)
    const st = fs.lstatSync(file)
    if (!st.size || st.nlink !== 1 || native.blocked(file))
      return blocked('Dependency evidence is empty, shared or unavailable.')
  }
  if (
    !Array.isArray(processes) ||
    processes.some((n) =>
      /^(node|npm|yarn|pnpm|bun|terraform|conan|deno|msbuild|gradle|python[0-9.]*|uv|pip|poetry|java|dotnet|cargo|rustc|ruby|bundle|cmake|ninja|go|gopls|swift|swiftc|swift-build|composer|php|dart|flutter|mix|elixir|beam.smp)$/i.test(
        n
      )
    )
  )
    return blocked('Build activity or unknown process state.')
  if (!fs.existsSync(p.join(dir, '.git'))) return blocked('Source control state unknown.')
  const git =
    process.platform === 'win32' ? p.join(process.env.ProgramFiles, 'Git', 'cmd', 'git.exe') : '/usr/bin/git'
  try {
    const output = require('child_process').execFileSync(
      git,
      [
        '--no-optional-locks',
        '-c',
        'core.fsmonitor=false',
        '-c',
        'core.hooksPath=',
        'status',
        '--porcelain',
        '--ignore-submodules=all',
      ],
      { cwd: dir, timeout: 10000, windowsHide: true, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }
    )
    if (output.length) return blocked('Uncommitted changes. Keep the project intact.')
    const tracked = require('child_process').execFileSync(
      git,
      [
        '--no-optional-locks',
        '-c',
        'core.fsmonitor=false',
        'ls-files',
        '--error-unmatch',
        '--',
        manifests[0],
        lock,
      ],
      { cwd: dir, timeout: 10000, windowsHide: true, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }
    )
    if (!tracked.trim()) return blocked('The manifest or dependency lock is not tracked.')
  } catch {
    return blocked('Could not verify repository state.')
  }
  return {
    eligible: true,
    tool,
    lock,
    generated,
    reason:
      tool +
      ' · tracked ' +
      lock +
      '. No working tree changes detected. Review ' +
      generated +
      ' in the owning tool. Restoring dependencies can require registry access and the original toolchain. No files were removed.',
  }
}
function due(rule, now, { idle, battery, locked, busy }) {
  return !!rule?.enabled && now >= rule.next && !battery && !locked && !busy && idle >= 300
}
// Query filesystem metadata only. Never open the databases or read browser secrets.
function browserProfiles(db, local = process.env.LOCALAPPDATA, roaming = process.env.APPDATA) {
  const rows = []
  function inspect(base, app, pattern, files) {
    let entries
    try {
      if (!native.local(base) || native.blocked(base) || !permitted(base, db)) return
      entries = fs.readdirSync(ordinary(base), { withFileTypes: true })
    } catch {
      return
    }
    for (const e of entries) {
      if (!e.isDirectory() || !pattern.test(e.name)) continue
      for (const [rel, kind] of files) {
        const path = p.join(base, e.name, rel)
        try {
          if (!permitted(path, db) || native.blocked(path)) continue
          const stat = fs.lstatSync(ordinary(path))
          if (stat.isFile() && stat.nlink === 1)
            rows.push({ profile: app + ' · ' + e.name, kind, size: stat.size, modified: stat.mtimeMs })
        } catch {}
      }
    }
  }
  profiles.forEach((rel, i) =>
    inspect(
      p.join(local, rel),
      ['Chrome', 'Edge', 'Brave', 'Vivaldi', 'Chromium', 'Edge Beta'][i],
      /^(Default|Profile \d+)$/,
      [
        ['History', 'History'],
        ['Network/Cookies', 'Cookies'],
      ]
    )
  )
  if (roaming)
    inspect(p.join(roaming, 'Mozilla', 'Firefox', 'Profiles'), 'Firefox', /./, [
      ['places.sqlite', 'History and bookmarks'],
      ['cookies.sqlite', 'Cookies'],
    ])
  return rows
}
module.exports = {
  applicationRoots,
  browserProfiles,
  residual,
  inventory,
  decision,
  inspect,
  cacheFiles,
  project,
  due,
}

// Only report evidence from the selected path. A familiar name alone never
// establishes that removing the file is safe or that it can be regenerated.
function explain(path, roots, processes) {
  const match = roots.filter((x) => inside(path, x.path)).sort((a, b) => b.path.length - a.path.length)[0]
  const result = {
    tool: match?.owner || match?.name || 'Unknown',
    evidence: match ? match.name + ' · ' + match.path : 'No known application folder matches.',
    rebuild: 'Unknown. Keep this file until you have an independent, verified copy.',
    cost: 'Unknown',
  }
  if (/\.(vhdx?|avhdx?|vmdk)$/i.test(path)) {
    result.rebuild =
      'Virtual disk. Use the owning application to manage snapshots and backups. Removing it can lose the entire filesystem.'
  } else if (match?.review) {
    result.rebuild =
      decision(match, processes) +
      '. The app can usually rebuild its cache. Offline data or an active session may still depend on it.'
    result.cost = 'May require another download. Local size does not predict network usage.'
  } else if (match?.category === 'AI') {
    result.rebuild =
      'Models may require a fresh download and matching access. Local conversation history can be unique.'
  } else if (match?.category === 'Developer') {
    result.rebuild =
      'May be shared across projects. Use the owning tool to inspect references and required versions.'
  } else if (/\.(exe|msi|msix|appx)$/i.test(path)) {
    result.rebuild =
      'Application or installer. Confirm that the original publisher still offers this version and retain license details.'
  }
  return result
}
module.exports.explain = explain

// Read directory names only. Never run a package manager or project script.
function packages(
  db,
  home = os.homedir(),
  local = process.env.LOCALAPPDATA,
  programData = process.env.ProgramData
) {
  const rows = [],
    visited = new Set()
  for (const [manager, base] of [
    ['Scoop', p.join(home, 'scoop', 'apps')],
    ['Scoop global', programData && p.join(programData, 'scoop', 'apps')],
    ['Yarn Classic global', local && p.join(local, 'Yarn', 'Data', 'global', 'node_modules')],
    ['pnpm global', local && p.join(local, 'pnpm', 'global', '5', 'node_modules')],
    ['Volta Node', local && p.join(local, 'Volta', 'tools', 'image', 'node')],
    ['NVM for Windows', p.join(home, 'AppData', 'Roaming', 'nvm')],
    ['VS Code Insiders extension', p.join(home, '.vscode-insiders', 'extensions')],
    ['VSCodium extension', p.join(home, '.vscode-oss', 'extensions')],
    ['Poetry environment', local && p.join(local, 'pypoetry', 'Cache', 'virtualenvs')],
    ['Python (pyenv)', p.join(home, '.pyenv', 'pyenv-win', 'versions')],
    ['Jupyter kernel', p.join(home, 'AppData', 'Roaming', 'jupyter', 'kernels')],
    ['Chocolatey', programData && p.join(programData, 'chocolatey', 'lib')],
    ['WinGet portable', local && p.join(local, 'Microsoft', 'WinGet', 'Packages')],
    ['npm global', p.join(home, 'AppData', 'Roaming', 'npm', 'node_modules')],
    ['Bun global', p.join(home, '.bun', 'install', 'global', 'node_modules')],
    ['VS Code extension', p.join(home, '.vscode', 'extensions')],
    ['Cursor extension', p.join(home, '.cursor', 'extensions')],
    ['Rust toolchain', p.join(home, '.rustup', 'toolchains')],
    ['Conda environment', p.join(home, '.conda', 'envs')],
    ['Miniconda environment', p.join(home, 'miniconda3', 'envs')],
    ['Anaconda environment', p.join(home, 'anaconda3', 'envs')],
    ['Python (uv tool)', home && p.join(home, 'AppData', 'Roaming', 'uv', 'tools')],
    ['.NET global tool', p.join(home, '.dotnet', 'tools', '.store')],
    ['pipx', p.join(home, '.local', 'pipx', 'venvs')],
  ]) {
    if (!base) continue
    const key = p.resolve(base).toLowerCase()
    if (visited.has(key)) continue
    visited.add(key)
    try {
      if (!permitted(base, db) || !native.local(base) || native.blocked(base)) continue
      const entries = fs.readdirSync(ordinary(base), { withFileTypes: true })
      for (const e of entries) {
        const child = p.join(base, e.name)
        if (!e.isDirectory() || e.name.startsWith('.') || !permitted(child, db) || native.blocked(child))
          continue
        if (e.name.startsWith('@') && p.basename(base) === 'node_modules') {
          try {
            for (const pkg of fs.readdirSync(ordinary(child), { withFileTypes: true })) {
              const path = p.join(child, pkg.name)
              if (
                !pkg.isDirectory() ||
                pkg.name.startsWith('.') ||
                !permitted(path, db) ||
                native.blocked(path)
              )
                continue
              rows.push({ manager, name: e.name + '/' + pkg.name })
              if (rows.length >= 1000) return rows
            }
          } catch {}
          continue
        }
        rows.push({ manager, name: e.name })
        if (rows.length >= 1000) return rows
      }
    } catch {}
  }
  return rows
}
function projectStorage(dir, db, progress) {
  const names = [
    'node_modules',
    '.next',
    '.nuxt',
    '.vite',
    '.turbo',
    'dist',
    'coverage',
    'target',
    'build',
    'bin',
    'obj',
    '.gradle',
    '.venv',
    'venv',
    '__pycache__',
    '.pytest_cache',
    '.mypy_cache',
    'vendor',
    '.build',
    '.dart_tool',
    '_build',
    'deps',
    '.terraform',
    'out',
    'DerivedData',
    '.angular',
    '.parcel-cache',
    '.svelte-kit',
    '.output',
    '.yarn',
    '.pnpm-store',
    '.tox',
    '__pypackages__',
    '.ruff_cache',
    '.nox',
    '.zig-cache',
    'zig-out',
    'cmake-build-debug',
    'cmake-build-release',
    'Pods',
    'Carthage',
    'packages',
  ]
  const measurements = []
  for (const e of fs.readdirSync(ordinary(dir), { withFileTypes: true })) {
    if (!names.includes(e.name) || !e.isDirectory()) continue
    const path = p.join(dir, e.name)
    if (!permitted(path, db) || native.blocked(path)) continue
    try {
      const exclude = [
        ...(db.get('settings', 'user')?.exclude || []),
        ...db
          .list('locations')
          .filter((x) => ['Vault', 'Sync'].includes(x.type))
          .map((x) => x.path),
      ]
      const s = scan(path, { progress, disk: true, exclude })
      const groups = new Map()
      for (const folder of s.folders) {
        const parts = p.relative(path, folder.path).split(p.sep)
        const group = parts[0]?.startsWith('@') ? parts.slice(0, 2).join('/') : parts[0] || 'Top level'
        groups.set(group, (groups.get(group) || 0) + folder.size)
      }
      const largest = [...groups.entries()].sort((a, b) => b[1] - a[1]).slice(0, 5)
      const warning = [
        '.yarn',
        'vendor',
        'packages',
        'Pods',
        'Carthage',
        '.terraform',
        'bin',
        'dist',
        'out',
        'build',
      ].includes(e.name)
        ? 'May contain patches, data or deliverables. Keep a verified backup.'
        : 'Dependencies or build state may be shared or needed offline.'
      measurements.push({ name: e.name, size: s.total, skipped: s.skipped, largest, warning })
    } catch {
      progress()
      measurements.push({ name: e.name, size: null })
    }
  }
  return measurements.sort((a, b) => b.size - a.size)
}
module.exports.packages = packages
module.exports.projectStorage = projectStorage

// Event 101 is a sample of slow starts, not a complete log of boot time.
function startupSummary(events) {
  const groups = new Map()
  for (const row of events) {
    if (
      typeof row.name !== 'string' ||
      !row.name.trim() ||
      ![row.duration, row.time].every((v) => Number.isSafeInteger(v) && v >= 0)
    )
      continue
    const key = row.name.toLowerCase()
    if (!groups.has(key)) groups.set(key, [])
    groups.get(key).push(row)
  }
  return [...groups.values()]
    .map((rows) => {
      rows.sort((a, b) => b.time - a.time)
      const delays = rows.map((x) => x.delay).filter((x) => Number.isSafeInteger(x) && x >= 0)
      const durations = rows.map((x) => x.duration).sort((a, b) => a - b)
      return {
        name: rows[0].name,
        latest: rows[0].time,
        count: rows.length,
        median: Math.round(
          (durations[Math.floor((rows.length - 1) / 2)] + durations[Math.floor(rows.length / 2)]) / 2
        ),
        worst: durations.at(-1),
        delay: delays.length ? Math.max(...delays) : null,
      }
    })
    .sort((a, b) => b.median - a.median)
}
module.exports.startupSummary = startupSummary
