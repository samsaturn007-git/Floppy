const { check, uid } = require('./files')
function sensitive(text, formats = []) {
  return (
    !text ||
    text.length > 8192 ||
    formats.some((f) =>
      /password|private|sensitive|exclude|monitorprocessing|canincludeinclipboardhistory|canuploadtocloud|concealed|transient/i.test(
        f
      )
    ) ||
    /(?:password|passcode|api[_ -]?key|secret|bearer\s|private key|otp\b|authorization|access[_-]?token|[?&](?:code|token|state|sig)=|(?:sk-|ghp_|github_pat_|xox[baprs]-|AIza|AKIA|eyJ)[\w.-]{8,}|(?:\d[ -]?){13,19}|^\s*\d{4,8}\s*$|\b[A-Za-z0-9_+=/-]{32,}\b)/i.test(
      text
    )
  )
}
function history() {
  let items = [],
    queue = [],
    enabled = false,
    paused = false
  function list(now = Date.now()) {
    items = items.filter((x) => x.until > now)
    queue = queue.filter((id) => items.some((x) => x.id === id))
    return { items, queue, enabled, paused }
  }
  function reset() {
    items = []
    queue = []
  }
  function set(value) {
    enabled = value
    if (!value) reset()
  }
  function record(text, formats = [], now = Date.now()) {
    if (
      !enabled ||
      paused ||
      sensitive(text, formats) ||
      /(?:^|\s)(?:cvv|cvc|pin|one.time (?:code|password)|verification code)\b|https?:\/\/[^\s/]+:[^\s/]+@/i.test(
        text
      )
    )
      return
    list(now)
    if (items.some((x) => x.text === text)) return
    if (items.length >= 50) {
      const spare = items.findLastIndex((x) => !x.star && !queue.includes(x.id))
      if (spare < 0) return
      items.splice(spare, 1)
    }
    const kind = /^https?:\/\/\S+$/i.test(text)
      ? 'Link'
      : /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(text)
        ? 'Email'
        : /^#[0-9a-f]{6}$/i.test(text)
          ? 'Color'
          : 'Text'
    items.unshift({ id: uid(), text, kind, until: now + 900000, star: false })
    items.length = Math.min(items.length, 50)
  }
  function act(action, id, copy) {
    list()
    if (action === 'pause') paused = !paused
    if (action === 'clear') reset()
    if (action === 'forget') {
      items = items.filter((x) => x.id !== id)
      queue = queue.filter((value) => value !== id)
    }
    if (action === 'dequeue') queue = queue.filter((value) => value !== id)
    if (action === 'clearQueue') queue = []
    if (action === 'earlier' || action === 'later') {
      const at = queue.indexOf(id),
        target = at + (action === 'earlier' ? -1 : 1)
      check(enabled && at >= 0 && target >= 0 && target < queue.length, 'Check the current queue.')
      queue.splice(at, 1)
      queue.splice(target, 0, id)
    }
    if (['copy', 'queue', 'star', 'next'].includes(action)) {
      const item = items.find((x) => x.id === (action === 'next' ? queue[0] : id))
      check(enabled && item, 'Clipboard entry expired.')
      if (action === 'star') item.star = !item.star
      else if (action === 'queue') {
        if (!queue.includes(id)) queue.push(id)
      } else {
        copy(item.text)
        if (action === 'next') queue.shift()
      }
    }
    return list()
  }
  return { set, record, reset, act, list }
}
module.exports = { history, sensitive }
