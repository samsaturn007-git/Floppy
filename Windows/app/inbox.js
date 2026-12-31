// One explicitly connected TLS mailbox. No background sync, local database or body fetches.
const { check, uid } = require('./files')
const fields = {
  uid: true,
  envelope: true,
  flags: true,
  size: true,
  internalDate: true,
  headers: ['list-unsubscribe'],
}
function destination(value) {
  check(
    typeof value === 'string' && value.length <= 2048 && !/[\s\\\x00-\x1f\x7f]|%0[ad]/i.test(value),
    'Check the destination in your mail app.'
  )
  if (/^mailto:[a-z0-9._+-]+@[a-z0-9.-]+\.[a-z]{2,}$/i.test(value)) return value
  const u = new URL(value)
  check(
    u.protocol === 'https:' &&
      /^https:\/\//i.test(value) &&
      !u.username &&
      !u.password &&
      !u.port &&
      /^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}$/i.test(u.hostname) &&
      !/\.(local|internal|localhost)$/i.test(u.hostname),
    'Use your mail app for this destination.'
  )
  return u.href
}
function row(x) {
  const time = Number(new Date(x.internalDate))
  check(
    Number.isSafeInteger(x.uid) &&
      x.uid > 0 &&
      Number.isFinite(time) &&
      Number.isSafeInteger(x.size) &&
      x.size >= 0,
    'Incomplete message metadata.'
  )
  const headers = x.headers?.toString('utf8').replace(/\r?\n[ \t]+/g, ' ') || ''
  const value = headers.match(/^list-unsubscribe:\s*(.+)$/im)?.[1]
  const unsubscribe = value?.match(/<((?:https:\/\/|mailto:)[^\s<>]{1,2048})>/i)?.[1]
  return {
    uid: x.uid,
    read: x.flags instanceof Set ? x.flags.has('\\Seen') : null,
    flagged: x.flags instanceof Set ? x.flags.has('\\Flagged') : null,
    time,
    subject: String(x.envelope?.subject || '(no subject)').slice(0, 200),
    sender: String(x.envelope?.from?.[0]?.address || 'Unknown').slice(0, 255),
    size: x.size,
    unsubscribe,
    message: x.envelope?.messageId,
  }
}
function inbox(
  factory = (opts) => new (require('./assets/mailbox.cjs').ImapFlow)(opts),
  onExpired = () => {}
) {
  let session,
    busy = false,
    timer
  function clear() {
    clearTimeout(timer)
    const client = session?.client
    session = null
    client?.close()
  }
  function valid(s) {
    check(s === session, 'Reconnect to this mailbox.')
  }
  function snapshot(s) {
    valid(s)
    return {
      account: s.account,
      token: s.token,
      rows: s.rows,
      more: !!s.more && s.rows.length < 1000,
      folders: Object.keys(s.folders),
      undo: s.undo.map((x) => ({ id: x.id, folder: x.source, count: x.rows.length })),
    }
  }
  async function request(args) {
    if (args.action === 'disconnect') {
      clear()
      return
    }
    if (args.action === 'status') return session?.rows ? snapshot(session) : null
    check(!busy, 'Finish the current mailbox request.')
    busy = true
    try {
      if (args.action === 'connect') {
        check(!session, 'Disconnect the current mailbox first.')
        const { host, user, password } = args
        check(
          typeof host === 'string' &&
            host.length <= 253 &&
            /^(?:[\w-]+\.)+[a-z]{2,63}$/i.test(host) &&
            user &&
            password,
          'Enter the IMAP hostname, username and app password.'
        )
        const client = factory({
          host,
          port: 993,
          secure: true,
          tls: { rejectUnauthorized: true, minVersion: 'TLSv1.2' },
          auth: { user, pass: password },
          logger: false,
          disableAutoIdle: true,
          connectionTimeout: 15000,
          socketTimeout: 120000,
        })
        const s = (session = { client, account: user + ' · ' + host, token: uid(), folders: {}, undo: [] })
        const expire = () => {
          if (session !== s) return
          clear()
          onExpired(s.token)
        }
        client.on('error', expire)
        client.once('close', expire)
        timer = setTimeout(expire, 15 * 60000)
        timer.unref()
        try {
          await client.connect()
          valid(s)
          const folders = await client.list()
          if (client.capabilities.has('MOVE') && client.capabilities.has('UIDPLUS')) {
            for (const tag of ['Archive', 'Trash']) {
              const choices = folders.filter(
                (f) =>
                  f.specialUse === '\\' + tag &&
                  f.path.toUpperCase() !== 'INBOX' &&
                  !f.flags?.has('\\Noselect')
              )
              if (choices.length === 1) s.folders[tag] = choices[0].path
            }
          }
          const mailbox = await client.mailboxOpen('INBOX', { readOnly: true })
          check(mailbox.uidValidity)
          s.validity = String(mailbox.uidValidity)
          s.more = mailbox.exists > 200
          s.rows = mailbox.exists
            ? (await client.fetchAll(Math.max(1, mailbox.exists - 199) + ':' + mailbox.exists, fields))
                .map(row)
                .reverse()
            : []
          check(
            s.rows.length <= 200 && new Set(s.rows.map((x) => x.uid)).size === s.rows.length,
            'Unexpected mailbox response.'
          )
          return snapshot(s)
        } catch {
          if (session === s) clear()
          throw Error('Unable to open this mailbox securely. Check app access or use the mail app.')
        }
      }
      const s = session
      check(s?.rows && args.token === s.token, 'Review the current mailbox again.')
      if (args.action === 'refresh') {
        const box = await s.client.mailboxOpen('INBOX', { readOnly: true })
        valid(s)
        check(String(box.uidValidity) === s.validity, 'Inbox changed. Reconnect.')
        const page = box.exists
          ? (await s.client.fetchAll(Math.max(1, box.exists - 199) + ':' + box.exists, fields))
              .map(row)
              .reverse()
          : []
        valid(s)
        check(
          page.length <= 200 && new Set(page.map((x) => x.uid)).size === page.length,
          'Unexpected mailbox response.'
        )
        s.rows = page
        s.more = box.exists > 200
        s.token = uid()
        delete s.plan
        delete s.handoff
        return snapshot(s)
      }
      if (args.action === 'older') {
        check(s.more && s.rows.length && s.rows.length < 1000, 'No more headers in this review.')
        const box = await s.client.mailboxOpen('INBOX', { readOnly: true })
        valid(s)
        check(String(box.uidValidity) === s.validity, 'Inbox changed. Reconnect.')
        const oldest = Math.min(...s.rows.map((x) => x.uid))
        const limit = Math.min(200, 1000 - s.rows.length)
        // Locate the oldest reviewed UID again. New mail changes EXISTS and
        // expunges can renumber sequence positions between requests.
        const anchor = async () => {
          const result = await s.client.fetchAll([oldest], { uid: true }, { uid: true })
          valid(s)
          check(
            result.length === 1 &&
              result[0].uid === oldest &&
              Number.isSafeInteger(result[0].seq) &&
              result[0].seq > 0,
            'Message order changed. Refresh the latest headers.'
          )
          return result[0].seq
        }
        const end = (await anchor()) - 1
        const start = Math.max(1, end - limit + 1)
        const page = end ? (await s.client.fetchAll(start + ':' + end, fields)).map(row).reverse() : []
        valid(s)
        check(
          (await anchor()) === end + 1 &&
            page.length === end - start + 1 &&
            page.every((x, i) => x.uid < (i ? page[i - 1].uid : oldest)),
          'Message order changed. Refresh the latest headers.'
        )
        s.rows.push(...page)
        s.more = start > 1
        s.token = uid()
        delete s.plan
        delete s.handoff
        return snapshot(s)
      }
      if (args.action === 'destination') {
        const message = s.rows.find((x) => x.uid === args.uid)
        const url = destination(message?.unsubscribe)
        s.handoff = { id: uid(), url, uid: message.uid, until: Date.now() + 60000 }
        return s.handoff
      }
      if (args.action === 'handoff') {
        const approved = s.handoff
        s.handoff = null
        check(
          approved &&
            args.id === approved.id &&
            approved.until > Date.now() &&
            destination(s.rows.find((x) => x.uid === approved.uid)?.unsubscribe) === approved.url,
          'Review this message again.'
        )
        return approved.url
      }
      if (args.action === 'review') {
        const back = s.undo.find((x) => x.id === args.undo)
        const destination = back ? 'INBOX' : s.folders[args.folder]
        const rows = back ? back.rows : s.rows.filter((x) => args.ids?.includes(x.uid))
        check(
          (back ||
            (!args.undo && Object.hasOwn(s.folders, args.folder) && rows.length === args.ids?.length)) &&
            rows.length > 0 &&
            rows.length <= 20,
          'Select 1–20 messages with a supported destination.'
        )
        s.plan = {
          id: uid(),
          until: Date.now() + 120000,
          source: back?.source || 'INBOX',
          validity: back?.validity || s.validity,
          rows,
          destination,
          trash: !back && args.folder === 'Trash',
          back,
        }
        return {
          id: s.plan.id,
          source: s.plan.source,
          destination,
          rows,
          trash: s.plan.trash,
          account: s.account,
        }
      }
      const plan = s.plan
      delete s.plan
      check(
        args.action === 'move' &&
          plan &&
          args.id === plan.id &&
          Date.now() < plan.until &&
          (!plan.trash || args.consent === true),
        'Review expired or consent missing.'
      )
      const { client } = s
      try {
        const folder = await client.mailboxOpen(plan.source, { readOnly: false })
        check(!folder.readOnly && String(folder.uidValidity) === plan.validity)
        const ids = plan.rows.map((x) => x.uid)
        const current = (await client.fetchAll(ids, fields, { uid: true })).map(row)
        check(
          current.length === ids.length &&
            plan.rows.every((x) => x.message && current.some((y) => JSON.stringify(y) === JSON.stringify(x)))
        )
        valid(s)
        check(client.capabilities.has('MOVE') && client.capabilities.has('UIDPLUS'))
        const result = await client.messageMove(ids, plan.destination, { uid: true })
        valid(s)
        check(
          result?.uidValidity &&
            result.uidMap?.size === ids.length &&
            ids.every((id) => result.uidMap.has(id))
        )
        const moved = plan.rows.map((x) => ({ ...x, uid: result.uidMap.get(x.uid) }))
        if (plan.back) {
          check(String(result.uidValidity) === s.validity)
          s.undo = s.undo.filter((x) => x !== plan.back)
          s.rows.unshift(...moved)
        } else {
          s.rows = s.rows.filter((x) => !ids.includes(x.uid))
          s.undo.unshift({
            id: uid(),
            source: plan.destination,
            validity: String(result.uidValidity),
            rows: moved,
          })
        }
        s.token = uid()
        delete s.handoff
        return snapshot(s)
      } catch {
        if (session === s) clear()
        throw Error(
          'Mailbox changed or a move could not be confirmed. Check both folders in your mail app before retrying.'
        )
      }
    } finally {
      busy = false
    }
  }
  return { clear, request }
}
module.exports = inbox
module.exports.destination = destination
