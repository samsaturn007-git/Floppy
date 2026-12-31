const { target } = require('./space-plan')
function sample(v, free, now = Date.now()) {
  const history = [...(v.history || [])]
  if (!history.length || now - history.at(-1).time >= 3600000) history.push({ time: now, free })
  const consecutive = now >= v.seen && now - v.seen <= 120000
  const lowSince = free < target(v) ? ((consecutive ? v.lowSince : null) ?? now) : null
  const alert = v.alerts && lowSince != null && now - lowSince >= 180000 && !(v.quietUntil > now)
  return {
    disk: {
      ...v,
      free,
      history: history.slice(-168),
      seen: now,
      lowSince,
      quietUntil: alert ? now + 86400000 : v.quietUntil,
    },
    alert: !!alert,
  }
}
module.exports = { sample }
