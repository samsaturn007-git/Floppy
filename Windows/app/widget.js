const { ipcRenderer } = require('electron')
window.addEventListener('DOMContentLoaded', () => {
  document.querySelector('button').onclick = () => window.close()
  window.onkeydown = (e) => {
    if (e.key === 'Escape') window.close()
  }
  const set = (key, text) => (document.getElementById(key).textContent = text)
  const bytes = (n, unit = '') =>
    Number.isFinite(n)
      ? (n >= 1e9
          ? (n / 1e9).toFixed(1) + ' GB'
          : n >= 1e6
            ? (n / 1e6).toFixed(1) + ' MB'
            : Math.round(n / 1000) + ' KB') + unit
      : 'Unavailable'
  ipcRenderer.on('reading', (_, s) => {
    const root = document.documentElement
    for (const key of ['theme', 'lightTheme', 'darkTheme']) root.dataset[key] = s[key] || ''
    root.dispatchEvent(new Event('widget-theme'))
    set('time', s.error ? 'Unavailable' : new Date().toLocaleTimeString())
    set('cpu', Number.isFinite(s.cpu) ? s.cpu + '%' : 'Unavailable')
    set('ram', bytes(s.available))
    set('disk', bytes(s.disk, '/s'))
    set('network', bytes(s.network, '/s'))
    set('space', s.free != null ? s.name + ' · ' + bytes(s.free) + ' free' : 'Disk unavailable')
    set('queue', s.count == null ? '' : s.count + ' queued')
  })
})
