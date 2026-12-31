// Data-only import. Never start Office, a browser, a script engine or a linked resource.
const { zipSync, unzipSync, Parser, SaxesParser } = require('./assets/documents.cjs')
const { check } = require('./files')
const { PDFDocument } = require('./assets/studio.cjs').pdf
const decode = (bytes) => new TextDecoder('utf-8', { fatal: true }).decode(bytes)
function importText(data, ext, blocks) {
  let out = ''
  const add = (text) => {
    check(out.length + text.length <= 256000, 'Use a shorter document.')
    out += text
  }
  if (['html', 'htm'].includes(ext)) {
    check(data.length <= 4 * 1024 * 1024)
    const skip = new Set(['head', 'script', 'style', 'template', 'iframe', 'noscript', 'object', 'svg'])
    let depth = 0
    const html = new Parser({
      onopentag(name) {
        if (skip.has(name)) depth++
        if (!depth && name === 'br') add('\n')
      },
      onclosetag(name) {
        if (skip.has(name)) depth--
        if (!depth && /^(p|div|li|h[1-6]|tr|section)$/.test(name)) add('\n')
      },
      ontext(t) {
        if (!depth) add(t.replace(/\s+/g, ' '))
      },
    })
    html.end(decode(data))
  } else {
    const pattern = {
      docx: /^word\/document\.xml$/,
      pptx: /^ppt\/slides\/slide\d+\.xml$/,
      xlsx: /^xl\/(sharedStrings|worksheets\/sheet\d+)\.xml$/,
    }[ext]
    let total = 0,
      count = 0
    const names = new Set()
    const parts = unzipSync(data, {
      filter: (f) => {
        check(
          ++count <= 4096 && !/\.bin$|vbaProject|activeX|embeddings\//i.test(f.name),
          'Embedded or active Office content is unsupported.'
        )
        if (!pattern.test(f.name)) return false
        check(
          !names.has(f.name) && names.size < 200 && (total += f.originalSize) <= 8 * 1024 * 1024,
          'Oversized or ambiguous Office document.'
        )
        names.add(f.name)
        return true
      },
    })
    const shared = []
    for (const name of [...names].sort((a, b) =>
      a.startsWith('xl/shared')
        ? -1
        : b.startsWith('xl/shared')
          ? 1
          : a.localeCompare(b, 'en', { numeric: true })
    )) {
      const table = name === 'xl/sharedStrings.xml'
      let value = '',
        type = '',
        leaf = ''
      let start = out.length,
        title = false,
        align = '',
        cells = [],
        column = 0
      const first = blocks?.length || 0
      if (!table) blocks?.push({ page: true })
      const parser = new SaxesParser({ xmlns: true })
      parser.on('doctype', () => {
        throw Error('External declarations are unsupported.')
      })
      parser.on('opentag', (t) => {
        leaf = t.local
        if (leaf === 'p') {
          start = out.length
          title = false
          align = ''
        }
        if (leaf === 'pStyle') title = /title|heading/i.test(t.attributes['w:val']?.value || '')
        if (leaf === 'jc') align = t.attributes['w:val']?.value
        if (leaf === 'ph') title = /title/i.test(t.attributes.type?.value || '')
        if (leaf === 'c' && blocks) {
          const ref = t.attributes.r?.value?.match(/^([A-Z]+)\d+$/)?.[1]
          column = ref ? [...ref].reduce((n, ch) => n * 26 + ch.charCodeAt(0) - 64, 0) - 1 : cells.length
          check(
            column >= cells.length && column < 24,
            'Choose a sheet with ordered cells and up to 24 columns.'
          )
        }
        if (leaf === 'c') {
          type = t.attributes.t?.value
          value = ''
        }
        if (leaf === 'si') value = ''
        if (leaf === 'br') add('\n')
        if (leaf === 'tab') add('\t')
      })
      parser.on('text', (t) => {
        if (leaf === 't' || (ext === 'xlsx' && leaf === 'v')) {
          if (ext === 'xlsx') value += t
          else add(t)
        }
      })
      parser.on('closetag', (t) => {
        leaf = ''
        if (t.local === 'si') shared.push(value)
        if (blocks && t.local === 'c') {
          while (cells.length < column) cells.push('')
          cells.push(type === 's' ? (shared[Number(value)] ?? '') : value)
        }
        if (blocks && t.local === 'row') {
          blocks.push({ cells })
          cells = []
        }
        if (blocks && t.local === 'p')
          for (const text of out.slice(start).split('\n')) blocks.push({ text, title, align })
        if (t.local === 'c') add((type === 's' ? (shared[Number(value)] ?? '') : value) + '\t')
        if (['p', 'row'].includes(t.local)) add('\n')
      })
      parser.write(decode(parts[name])).close()
      if (blocks && ext === 'xlsx') {
        const columns = blocks.slice(first).reduce((n, row) => Math.max(n, row.cells?.length || 0), 1)
        for (const row of blocks.slice(first)) row.columns = columns
      }
      if (!table) add('\n')
    }
  }
  check(out.trim(), 'No supported text found.')
  return out.trim()
}
function editable(pages) {
  const escape = (s) =>
    s
      .replace(/[\x00-\x08\x0b\x0c\x0e-\x1f]/g, '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
  const body = pages
    .map((page) =>
      page
        .split(/\r?\n/)
        .map((row) => '<w:p><w:r><w:t xml:space="preserve">' + escape(row) + '</w:t></w:r></w:p>')
        .join('')
    )
    .join('<w:p><w:r><w:br w:type="page"/></w:r></w:p>')
  const files = {
    '[Content_Types].xml':
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>',
    '_rels/.rels':
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>',
    'word/document.xml':
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>' +
      body +
      '</w:body></w:document>',
  }
  const bytes = Buffer.from(
    zipSync(Object.fromEntries(Object.entries(files).map(([k, v]) => [k, Buffer.from(v)])))
  )
  check(importText(bytes, 'docx').length > 0)
  return { bytes, ext: 'docx' }
}
async function passwordCopy(data, password, protect) {
  check(
    typeof password === 'string' &&
      !/[\0\r\n]/.test(password) &&
      Buffer.byteLength(password) <= 127 &&
      password.length >= (protect ? 8 : 1),
    'Enter a valid password. New passwords need at least eight characters.'
  )
  check(data.length <= 32 * 1024 * 1024, 'Use a PDF up to 32 MiB.')
  async function run(input, encrypt) {
    const q = await require('./assets/qpdf')({ noInitialRun: true, print: () => {}, printErr: () => {} })
    try {
      q.FS.writeFile('/input.pdf', input)
      const args = encrypt
        ? ['--encrypt', password, password, '256', '--']
        : ['--password=' + password, '--decrypt']
      check(q.callMain([...args, '/input.pdf', '/copy.pdf']) === 0)
      return Buffer.from(q.FS.readFile('/copy.pdf'))
    } catch {
      throw Error('Check the password and PDF format. No copy saved.')
    } finally {
      q.HEAPU8?.fill(0)
    }
  }
  const original = await PDFDocument.load(data, { ignoreEncryption: true })
  check(original.isEncrypted !== protect, 'Choose the matching protection operation.')
  const bytes = await run(data, protect)
  const copy = await PDFDocument.load(bytes, { ignoreEncryption: true })
  check(copy.isEncrypted === protect, 'Protection check failed.')
  const reopened = protect ? await PDFDocument.load(await run(bytes, false)) : copy
  const pages = reopened.getPageCount()
  check(pages > 0 && (!protect || original.getPageCount() === pages), 'PDF readback failed.')
  return { bytes, ext: 'pdf', pages }
}
module.exports = { importText, editable, passwordCopy }
