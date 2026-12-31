// Optional, publisher-configured device leases. No billing or file-operation
// enforcement. Never accept endpoints, device identifiers or keys over IPC.
const { check } = require('./files'),
  c = require('node:crypto')
function activation({ db, safeStorage, config, http = fetch, now = Date.now }) {
  let busy = false
  const read = () => db.get('entitlements', 'windows')
  const decrypt = (x) => safeStorage.decryptString(Buffer.from(x, 'base64'))
  const encrypt = (x) => safeStorage.encryptString(x).toString('base64')
  function verify(receipt, device, nonce) {
    const { payload, signature } = receipt
    check(
      typeof payload === 'string' &&
        payload.length <= 4096 &&
        typeof signature === 'string' &&
        c.verify(null, Buffer.from(payload), config.publicKey, Buffer.from(signature, 'base64')),
      'Invalid publisher receipt.'
    )
    const lease = JSON.parse(payload)
    check(
      lease.product === 'Floppy.Windows' &&
        lease.device === device &&
        (!nonce || lease.nonce === nonce) &&
        ['active', 'released'].includes(lease.state) &&
        Number.isSafeInteger(lease.issued) &&
        lease.issued <= now() + 300000 &&
        Number.isSafeInteger(lease.until) &&
        lease.until >= lease.issued,
      'Invalid device lease.'
    )
    return lease
  }
  function status() {
    if (!config) return { available: false }
    const row = read()
    if (!row?.receipt) return { available: true, active: false }
    const lease = verify(JSON.parse(decrypt(row.receipt)), row.device)
    return {
      available: true,
      registered: true,
      active: lease.state === 'active' && lease.until > now() && lease.issued <= now() + 300000,
      until: lease.until,
    }
  }
  return async ({ action = 'status', code } = {}) => {
    if (action === 'status') return status()
    check(!busy && config && safeStorage.isEncryptionAvailable(), 'Activation unavailable.')
    const endpoint = new URL(config.endpoint)
    check(
      endpoint.protocol === 'https:' &&
        !endpoint.username &&
        !endpoint.password &&
        !endpoint.search &&
        !endpoint.hash
    )
    check(['activate', 'renew', 'release'].includes(action), 'Unknown activation action.')
    let row = read()
    if (!row) row = db.put('entitlements', { id: 'windows', device: c.randomUUID() })
    if (action === 'activate')
      check(
        !row.receipt && typeof code === 'string' && /^[a-z0-9_-]{12,256}$/i.test(code),
        'Check your activation code.'
      )
    else check(row.receipt && row.refresh, 'Activate this device first.')
    // A lost renewal reply must be retried with the same nonce and token.
    const nonce = row.pending?.action === action ? row.pending.nonce : c.randomUUID()
    if (row.pending?.action === 'renew' && action === 'release')
      throw Error('Retry the interrupted renewal before releasing.')
    if (action === 'renew') row = db.put('entitlements', { ...row, pending: { action, nonce } })
    busy = true
    try {
      const result = await http(endpoint, {
        method: 'POST',
        redirect: 'error',
        signal: AbortSignal.timeout(15000),
        headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
        body: JSON.stringify({
          action,
          product: 'Floppy.Windows',
          nonce,
          device: row.device,
          ...(action === 'activate' ? { code } : { refresh: decrypt(row.refresh) }),
        }),
      })
      if (!result.ok && action === 'renew' && result.status === 403)
        db.put('entitlements', { ...row, pending: null })
      check(result.ok, 'Activation request was declined. Existing receipts kept.')
      const chunks = []
      let length = 0
      for await (const chunk of result.body) {
        length += chunk.length
        check(length <= 16384)
        chunks.push(chunk)
      }
      const { payload, signature, refresh } = JSON.parse(Buffer.concat(chunks))
      const receipt = { payload, signature },
        lease = verify(receipt, row.device, nonce)
      check(Math.abs(now() - lease.issued) <= 300000, 'Check the system clock.')
      if (action === 'release') {
        check(lease.state === 'released')
        db.drop('entitlements', row.id)
      } else {
        check(
          lease.state === 'active' &&
            lease.until > now() &&
            typeof refresh === 'string' &&
            refresh.length >= 16 &&
            refresh.length <= 2048
        )
        db.put('entitlements', {
          ...row,
          pending: null,
          receipt: encrypt(JSON.stringify(receipt)),
          refresh: encrypt(refresh),
        })
      }
      return status()
    } finally {
      busy = false
    }
  }
}
module.exports = activation
