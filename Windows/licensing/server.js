// Run behind an approved HTTPS proxy. No admin endpoint.
const fs = require('node:fs'),
  p = require('node:path'),
  c = require('node:crypto')
const { licensing, handler } = require('./service')
const [action, param] = process.argv.slice(2)
if (!['serve', 'issue', 'revoke'].includes(action))
  throw Error('Use serve, issue <seats> or revoke <license UUID>.')
process.umask(0o077)
const { FLOPPY_LICENSE_DB: path, FLOPPY_LEASE_KEY: file } = process.env
if (![path, file].every((x) => x && p.isAbsolute(x)))
  throw Error('Set absolute database and private key paths.')
const service = licensing({ path, key: c.createPrivateKey(fs.readFileSync(file)) })
if (action === 'serve') {
  const server = require('node:http').createServer(
    { requestTimeout: 10000, headersTimeout: 5000, maxHeaderSize: 8192 },
    handler(service)
  )
  server.maxConnections = 48
  server.setTimeout(12000)
  server.listen(8787, '127.0.0.1')
  for (const name of ['SIGTERM', 'SIGINT']) process.once(name, () => server.close(() => service.close()))
} else {
  try {
    if (action === 'issue') {
      if (!process.env.FLOPPY_ISSUE_FILE || !p.isAbsolute(process.env.FLOPPY_ISSUE_FILE))
        throw Error('Choose a new private issuance file.')
      const fd = fs.openSync(process.env.FLOPPY_ISSUE_FILE, 'wx', 0o600)
      try {
        const ticket = service.issue(Number(param))
        fs.writeFileSync(fd, JSON.stringify(ticket))
        fs.fsyncSync(fd)
      } finally {
        fs.closeSync(fd)
      }
    } else service.revoke(param)
  } finally {
    service.close()
  }
}
