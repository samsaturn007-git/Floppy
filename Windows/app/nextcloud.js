const { check } = require('./files')
const { setTimeout: wait } = require('timers/promises')
async function authorize(url, open, signal, http = fetch) {
  const base = new URL(url.includes('://') ? url : 'https://' + url)
  function validate(value) {
    const u = new URL(value)
    check(
      u.protocol === 'https:' && u.origin === base.origin && !u.username && !u.password && !u.hash,
      'Use the final HTTPS address of the Nextcloud server.'
    )
    return u
  }
  validate(base)
  base.search = ''
  base.pathname =
    base.pathname.split(/\/(?:index\.php|apps\/files|remote\.php)(?:\/|$)/)[0].replace(/\/+$/, '') + '/'
  async function post(url, token) {
    const response = await http(validate(url), {
      method: 'POST',
      body: token ? new URLSearchParams({ token }) : '',
      headers: { 'user-agent': 'Floppy for Windows', accept: 'application/json' },
      redirect: 'error',
      signal: AbortSignal.any([signal, AbortSignal.timeout(20000)]),
    })
    if (token && response.status === 404) {
      await response.body?.cancel()
      return
    }
    check(
      response.status === 200,
      'Nextcloud sign-in failed. Check the server address or use an app password.'
    )
    const data = []
    let size = 0
    for await (const buf of response.body) {
      size += buf.length
      check(size <= 65536, 'Nextcloud response too large.')
      data.push(buf)
    }
    return JSON.parse(Buffer.concat(data))
  }
  const flow = await post(new URL('index.php/login/v2', base))
  validate(flow.poll.endpoint)
  check(flow.poll.token && flow.poll.token.length <= 4096)
  await open(validate(flow.login).href)
  for (let i = 0; i < 150; i++) {
    const grant = await post(flow.poll.endpoint, flow.poll.token)
    if (!grant) {
      await wait(2000, null, { signal })
      continue
    }
    const server = validate(grant.server),
      user = grant.loginName
    check(
      !server.search &&
        typeof user === 'string' &&
        user &&
        !/[\\/\x00-\x1f]/.test(user) &&
        !['.', '..'].includes(user) &&
        grant.appPassword,
      'Invalid Nextcloud grant.'
    )
    server.pathname =
      server.pathname.replace(/\/+$/, '') + '/remote.php/dav/files/' + encodeURIComponent(user) + '/'
    return { user, password: grant.appPassword, url: server.href }
  }
  throw Error('Nextcloud sign-in timed out.')
}
module.exports = authorize
