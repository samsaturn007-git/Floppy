const fs = require('fs'),
  p = require('path'),
  crypto = require('crypto'),
  readline = require('readline')
const { check, uid, scan, stamp, ordinary } = require('./files')
const root = p.join(process.env.LOCALAPPDATA, 'Floppy')
const db = require('./state')(root)
const desktop = process.argv[2] === '--desktop-plugin'
let session,
  until = 0
const grantID = desktop ? 'desktop' : crypto.hash('sha256', process.env.FLOPPY_GRANT || '')
const candidates = new Map()
const { permitted, inside, protect } = require('./scope')
let priorScope
const tools = [
  'scan',
  'list_candidates',
  'propose_organization',
  'propose_offload',
  'propose_trash',
  'request_undo',
]
function invoke(method, params = {}) {
  const g = db.get('grants', grantID)
  if (!desktop || method === 'tools/call') check(g && g.expires > Date.now(), 'Access expired or revoked.')
  if (method === 'initialize')
    return {
      protocolVersion: params.protocolVersion || '2025-03-26',
      capabilities: { tools: {} },
      serverInfo: { name: 'floppy', version: require('../package.json').version },
    }
  if (method === 'ping') return {}
  if (method === 'tools/list')
    return {
      tools: tools.map((name) => ({
        name,
        description:
          name === 'request_undo'
            ? 'Request undo by approved proposal ID'
            : name.startsWith('propose')
              ? 'Submit candidate ID for human review'
              : 'Read up to 500 local file summaries',
        inputSchema: {
          type: 'object',
          properties: name === 'scan' || name === 'list_candidates' ? {} : { id: { type: 'string' } },
          required: name === 'scan' || name === 'list_candidates' ? [] : ['id'],
          additionalProperties: false,
        },
      })),
    }
  check(method === 'tools/call' && tools.includes(params.name), 'Unknown tool.')
  const name = params.name,
    id = params.arguments?.id
  check(
    Object.keys(params.arguments || {}).every((k) => k === 'id'),
    'Unknown argument.'
  )
  if (desktop && (session !== g.session || Date.now() >= until)) {
    candidates.clear()
    const prompt =
      'Allow a local plugin to see ' +
      (g.names ? 'filenames, IDs and sizes' : 'file IDs and sizes') +
      ' for 15 minutes? ' +
      g.path +
      ' — Floppy cannot identify the host. Only allow a request you started.'
    const answer = require('child_process').execFileSync(
      p.join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
      [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        "$w=New-Object -ComObject WScript.Shell; $w.Popup($env:FLOPPY_PROMPT,90,'Floppy',292)",
      ],
      { encoding: 'utf8', windowsHide: true, env: { ...process.env, FLOPPY_PROMPT: prompt } }
    )
    check(answer.trim() === '6', 'Session denied.')
    session = g.session
    until = Date.now() + 900000
  }
  const valid = () => {
    const latest = db.get('grants', grantID)
    return (
      latest &&
      latest.expires > Date.now() &&
      (!desktop || (session === latest.session && Date.now() < until))
    )
  }
  check(valid() && permitted(g.path, db))
  protect(g.path, db, root)
  const excluded = [
    root,
    ...(db.get('settings', 'user')?.exclude || []),
    ...db
      .list('locations')
      .filter((x) => ['Sync', 'Vault'].includes(x.type))
      .map((x) => x.path),
  ]
  const scope = JSON.stringify([g.session, g.path, g.folder, g.names, excluded])
  if (scope !== priorScope) {
    candidates.clear()
    priorScope = scope
  }
  let value
  if (name === 'scan' || name === 'list_candidates') {
    if (name === 'scan') {
      candidates.clear()
      for (const x of scan(g.path, { exclude: excluded })
        .items.sort((a, b) => b.size - a.size)
        .filter((x) => fs.lstatSync(x.path).nlink === 1)
        .slice(0, 500))
        candidates.set(uid(), { ...x, identity: stamp(x.path) })
    }
    value = [...candidates].map(([id, x]) => ({ id, bytes: x.size, name: g.names ? x.name : undefined }))
  } else {
    let x = candidates.get(id)
    if (name === 'request_undo') {
      const prior = db.get('requests', id)
      check(prior?.grant === grantID && prior.receipt, 'No matching approved action.')
      x = prior
    } else {
      check(
        x && inside(x.path, g.path) && permitted(x.path, db) && stamp(ordinary(x.path)) === x.identity,
        'Rescan first.'
      )
    }
    if (name === 'propose_offload') check(g.folder, 'No copy destination.')
    check(
      db.list('requests').filter((x) => x.grant === grantID && !x.status && x.expires > Date.now()).length <
        20,
      'Review pending requests first.'
    )
    check(valid())
    candidates.delete(id)
    const r = db.put('requests', {
      id: uid(),
      grant: grantID,
      session: g.session,
      path: x.path,
      identity: x.identity,
      action: name,
      folder: g.folder,
      prior: x.receipt,
      expires: Date.now() + 900000,
    })
    value = { proposal: r.id, status: 'Awaiting review' }
  }
  check(valid())
  return { content: [{ type: 'text', text: JSON.stringify(value) }] }
}
if (process.argv[2] === '--preview') {
  try {
    const rows = JSON.parse(invoke('tools/call', { name: 'scan' }).content[0].text)
      .slice(0, 20)
      .map((x) => {
        if (x.name) x.proposedFolder = candidates.get(x.id).kind
        return x
      })
    console.log(
      process.argv.includes('--json')
        ? JSON.stringify(rows)
        : rows
            .map(
              (x) =>
                (x.name || x.id) +
                ' · ' +
                x.bytes +
                ' bytes' +
                (x.proposedFolder ? ' → ' + x.proposedFolder : '')
            )
            .join('\n')
    )
  } catch {
    console.error('Preview denied. Check the current grant.')
    process.exitCode = 1
  }
  db.close()
} else
  readline.createInterface({ input: process.stdin }).on('line', (line) => {
    let id = null
    try {
      check(line.length <= 65536)
      const msg = JSON.parse(line.replace(/^\uFEFF/, ''))
      if (msg.id === undefined) return
      id = msg.id
      console.log(JSON.stringify({ jsonrpc: '2.0', id, result: invoke(msg.method, msg.params) }))
    } catch {
      console.log(
        JSON.stringify({
          jsonrpc: '2.0',
          id,
          error: {
            code: -32602,
            message: 'Request denied or invalid. Check grant, candidate and approval status.',
          },
        })
      )
    }
  })
