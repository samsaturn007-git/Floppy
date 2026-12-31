// Publisher-side only. Single SQLite writer. No mailbox, account, device name,
// file path, payment information, plaintext secret or client IP in the database.
const { DatabaseSync } = require('node:sqlite')
const c = require('node:crypto')
const product = 'Floppy.Windows'
const hash = (s) => c.hash('sha256', s)
const uuid = (s) => typeof s === 'string' && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(s)
function expect(ok) {
  if (!ok) throw Error('Lease unavailable.')
}
function licensing({ path, key, now = Date.now, leaseMs = 7 * 86400000 }) {
  expect(
    key?.type === 'private' &&
      key.asymmetricKeyType === 'ed25519' &&
      Number.isSafeInteger(leaseMs) &&
      leaseMs > 0 &&
      leaseMs <= 31 * 86400000
  )
  const db = new DatabaseSync(path)
  db.exec(
    'PRAGMA busy_timeout=3000;PRAGMA foreign_keys=ON;PRAGMA journal_mode=WAL;PRAGMA synchronous=FULL;' +
      'CREATE TABLE IF NOT EXISTS license(id TEXT PRIMARY KEY,digest TEXT UNIQUE NOT NULL,seats INTEGER NOT NULL,revoked INTEGER NOT NULL DEFAULT 0);' +
      'CREATE TABLE IF NOT EXISTS seat(device TEXT PRIMARY KEY,license TEXT NOT NULL REFERENCES license(id),expires INTEGER NOT NULL,seed TEXT NOT NULL,token TEXT NOT NULL,previous TEXT,nonce TEXT,released INTEGER NOT NULL);' +
      'CREATE INDEX IF NOT EXISTS capacity ON seat(license,expires)'
  )
  const sign = (text) => c.sign(null, Buffer.from(text), key)
  function issue(seats) {
    expect(Number.isSafeInteger(seats) && seats >= 1 && seats <= 1000)
    const id = c.randomUUID(),
      code = c.randomBytes(32).toString('base64url')
    db.prepare('INSERT INTO license(id,digest,seats) VALUES(?,?,?)').run(id, hash(code), seats)
    return { id, code }
  }
  function revoke(id) {
    expect(uuid(id) && db.prepare('UPDATE license SET revoked=1 WHERE id=?').run(id).changes === 1)
  }
  const secret = (device, seed) =>
    sign('Floppy.Windows/refresh/v1/' + device + '/' + seed).toString('base64url')
  function request(req) {
    const { device, nonce, action, code, refresh } = req
    expect(
      req.product === product &&
        uuid(device) &&
        uuid(nonce) &&
        ['activate', 'renew', 'release'].includes(action)
    )
    const deviceHash = hash(device)
    const activate = action === 'activate',
      release = action === 'release'
    if (activate) expect(typeof code === 'string' && /^[\w-]{43}$/.test(code))
    else expect(typeof refresh === 'string' && /^[\w-]{86}$/.test(refresh))
    db.exec('BEGIN IMMEDIATE')
    try {
      const issued = now()
      const old = db.prepare('SELECT * FROM seat WHERE device=?').get(deviceHash)
      const grant = activate
        ? db.prepare('SELECT * FROM license WHERE digest=?').get(hash(code))
        : old && db.prepare('SELECT * FROM license WHERE id=?').get(old.license)
      expect(grant && (release || !grant.revoked))
      const retry = !activate && !release && old.previous === hash(refresh) && old.nonce === nonce
      if (!activate) expect((old.token === hash(refresh) || retry) && (release || !old.released))
      else expect(!old || old.released || old.license === grant.id || old.expires <= issued)
      let until = issued,
        next
      if (release) {
        db.prepare('UPDATE seat SET expires=?,released=1,previous=NULL,nonce=NULL WHERE device=?').run(
          issued,
          deviceHash
        )
      } else {
        const count = db
          .prepare(
            'SELECT count(*) AS n FROM seat WHERE license=? AND device<>? AND expires>? AND released=0'
          )
          .get(grant.id, deviceHash, issued)
        expect(count.n < grant.seats)
        const seed = retry ? old.seed : c.randomUUID()
        next = secret(deviceHash, seed)
        until = issued + leaseMs
        db.prepare(
          'INSERT OR REPLACE INTO seat(device,license,expires,seed,token,previous,nonce,released) VALUES(?,?,?,?,?,?,?,0)'
        ).run(deviceHash, grant.id, until, seed, hash(next), activate ? null : hash(refresh), nonce)
      }
      const payload = JSON.stringify({
        product,
        device,
        nonce,
        issued,
        until,
        state: release ? 'released' : 'active',
      })
      const result = { payload, signature: sign(payload).toString('base64'), refresh: next }
      db.exec('COMMIT')
      return result
    } catch (e) {
      db.exec('ROLLBACK')
      throw e
    }
  }
  return { issue, revoke, request, close: () => db.close() }
}
// Only loopback publisher processes can reach this listener. Use a TLS
// reverse proxy with per-client rate limits and request logging disabled.
function handler(service) {
  let window = 0,
    count = 0
  return async (req, res) => {
    function send(status, body = {}) {
      res.writeHead(status, {
        'content-type': 'application/json',
        'cache-control': 'no-store',
        connection: 'close',
      })
      res.end(JSON.stringify(body))
    }
    if (Date.now() - window >= 60000) {
      window = Date.now()
      count = 0
    }
    if (++count > 600) return send(429)
    if (
      req.method !== 'POST' ||
      req.url !== '/lease' ||
      req.headers['content-type'] !== 'application/json' ||
      req.headers['content-encoding'] ||
      req.headers.origin
    )
      return send(400)
    if (!/^\d+$/.test(req.headers['content-length']) || Number(req.headers['content-length']) > 4096)
      return send(413)
    try {
      const chunks = []
      let total = 0
      for await (const b of req) {
        total += b.length
        expect(total <= 4096)
        chunks.push(b)
      }
      const r = service.request(JSON.parse(Buffer.concat(chunks)))
      return send(200, r)
    } catch {
      return send(403)
    }
  }
}
module.exports = { licensing, handler }
