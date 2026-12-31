const { check } = require('./files')
function pixels(task, bytes, width, height) {
  check(process.platform === 'win32', 'This Windows image component is unavailable.')
  const p = require('node:path')
  return new Promise((resolve, reject) => {
    const child = require('node:child_process').execFile(
      p.join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
      [
        '-NoLogo',
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        require('fs').readFileSync(p.join(__dirname, 'pixels.ps1'), 'utf8'),
      ],
      {
        windowsHide: true,
        timeout: 45000,
        maxBuffer: 96 * 1024 * 1024,
        env: {
          ...process.env,
          FLOPPY_PIXEL_TASK: task,
          FLOPPY_WIDTH: String(width),
          FLOPPY_HEIGHT: String(height),
        },
      },
      (err, out) => {
        if (err)
          return reject(
            Error(
              'Windows codec or detector unavailable. Check the installed image extensions and choose a still image up to 16 MP.'
            )
          )
        try {
          resolve(['heic', 'decode'].includes(task) ? Buffer.from(out.trim(), 'base64') : JSON.parse(out))
        } catch {
          reject(Error('Unexpected image response.'))
        }
      }
    )
    child.stdin.on('error', () => {})
    child.stdin.end(bytes.toString('base64'))
  })
}
function textMasks(tsv) {
  const lines = new Map()
  for (const line of tsv.split('\n')) {
    const fields = line.split('\t')
    if (fields[0] !== '5') continue
    const key = fields.slice(1, 5).join('.')
    const [x, y, w, h] = fields.slice(6, 10).map(Number)
    const r = lines.get(key) || { x, y, right: x + w, bottom: y + h, text: '' }
    r.x = Math.min(r.x, x)
    r.y = Math.min(r.y, y)
    r.right = Math.max(r.right, x + w)
    r.bottom = Math.max(r.bottom, y + h)
    r.text += ' ' + fields.slice(11).join('')
    lines.set(key, r)
  }
  return [...lines.values()]
    .filter((r) =>
      /@|\b(?:email|address|phone|passport|password|account|aadhaar|dob|gstin|card)\b|(?:\d[\s.()+-]*){5}/i.test(
        r.text
      )
    )
    .map((r) => [r.x - 6, r.y - 5, r.right - r.x + 12, r.bottom - r.y + 10])
}
module.exports = { pixels, textMasks }

// A missing codec, wrong container or changed dimensions must fail before publication.
async function heicPreview(bytes, width, height, codec = pixels) {
  const length = bytes.length >= 16 ? bytes.readUInt32BE(0) : 0
  check(
    length >= 16 &&
      length <= Math.min(1024, bytes.length) &&
      length % 4 === 0 &&
      bytes.toString('ascii', 4, 8) === 'ftyp',
    'Invalid HEIC output.'
  )
  let hevc = false
  for (let i = 8; i < length; i += 4)
    if (i !== 12 && ['heic', 'heix'].includes(bytes.toString('ascii', i, i + 4))) hevc = true
  check(hevc, 'Windows did not produce a compatible HEIC image.')
  const png = await codec('decode', bytes)
  check(
    require('./image-export').staticPhoto(png, 'png') &&
      png.readUInt32BE(16) === width &&
      png.readUInt32BE(20) === height,
    'HEIC image changed dimensions on readback.'
  )
  return png
}
module.exports.heicPreview = heicPreview
