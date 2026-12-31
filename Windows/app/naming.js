// A disposable worker keeps document bytes out of the renderer and journal.
// PDFium, Tesseract and the English model are bundled. No network access.
const { parentPort, workerData } = require('node:worker_threads')
const fs = require('node:fs'),
  p = require('node:path')
const { reviewedFile, info, safe, check } = require('./files')
let pdf, core, api
async function recognize(input, raster, boxes = false) {
  if (!core) {
    core = await require('./assets/tesseract-core-simd-lstm.js')({ printErr: () => {} })
    const data = fs.readFileSync(p.join(__dirname, 'assets', 'eng.traineddata.gz'))
    core.FS.writeFile('/eng.traineddata', require('node:zlib').gunzipSync(data))
    api = new core.TessBaseAPI()
    check(api.Init('/', 'eng', 1) === 0, 'Could not load the local OCR model.')
    api.SetPageSegMode(6)
  }
  let ptr
  try {
    if (raster) {
      const { width, height, data } = raster
      ptr = core._malloc(data.length)
      check(ptr && data.length === width * height, 'Invalid page image.')
      core.HEAPU8.set(data, ptr)
      api.SetImage(ptr, width, height, 1, width)
    } else {
      core.FS.writeFile('/input', input)
      check(api.SetImageFile(1, 0) === 0, 'Unsupported image.')
    }
    return boxes ? api.GetTSVText(0) : api.GetUTF8Text()
  } finally {
    api.Clear()
    if (ptr) core._free(ptr)
    if (!raster) core.FS.unlink('/input')
  }
}
async function excerpt(x) {
  if (['txt', 'md', 'csv', 'rtf', 'log', 'json', 'html'].includes(x.ext)) {
    const b = Buffer.alloc(2048),
      fd = fs.openSync(x.path, 'r')
    try {
      return b.toString('utf8', 0, fs.readSync(fd, b))
    } finally {
      fs.closeSync(fd)
    }
  }
  if (x.ext === 'pdf' && x.size <= 128 * 1024 * 1024) {
    pdf ??= await require('./assets/pdfium.cjs').PDFiumLibrary.init()
    const doc = await pdf.loadDocument(fs.readFileSync(x.path))
    try {
      const page = doc.getPage(0),
        text = page.getText()
      if (text.trim()) return text
      const { originalWidth: w, originalHeight: h } = page.getOriginalSize()
      const scale = Math.min(1600 / w, 2000 / h, 4)
      check(scale > 0 && w > 0 && h > 0)
      return await recognize(null, await page.render({ scale, colorSpace: 'Gray' }))
    } finally {
      doc.destroy()
    }
  }
  if (['jpg', 'jpeg', 'tif', 'tiff', 'png', 'bmp'].includes(x.ext) && x.size <= 32 * 1024 * 1024)
    return recognize(fs.readFileSync(x.path))
  return ''
}
async function suggest({ path, identity }) {
  const before = reviewedFile(path, identity)
  const x = info(path)
  let text = ''
  try {
    text = (await excerpt(x)).trim().slice(0, 600)
  } catch {}
  reviewedFile(path, before)
  const words = new Set((x.name + ' ' + text).toLowerCase().split(/[^\p{L}]+/u))
  const folders = {
    invoice: 'Invoices',
    receipt: 'Receipts',
    statement: 'Statements',
    screenshot: 'Screenshots',
    resume: 'Résumés',
  }
  const folder = Object.entries(folders).find(([key]) => words.has(key))?.[1] || x.kind
  for (const line of text.split(/[\r\n]+/)) {
    const title = (line.match(/[\p{L}\p{N}]+/gu) || []).slice(0, 8).join(' ')
    if (title.length > 3 && title.length <= 70 && /\p{L}/u.test(title)) {
      try {
        return { name: safe(title + p.extname(x.name)), folder }
      } catch {}
    }
  }
  return { name: x.name, folder }
}
async function run() {
  const results = []
  for (const file of workerData.files) {
    if (workerData.index) {
      const id = reviewedFile(file.path, file.identity)
      const text = await excerpt(info(file.path)).catch(() => '')
      reviewedFile(file.path, id)
      results.push(text.slice(0, 16000))
    } else results.push(await suggest(file))
  }
  parentPort.postMessage({ results })
}
module.exports = { recognize, excerpt }
if (require.main === module) run().catch((e) => parentPort.postMessage({ error: e.message }))
