// Only bundled fonts. Reject unsupported glyphs rather than silently
// dropping characters from invoices and converted documents.
const fs = require('node:fs'),
  p = require('node:path')
const { check } = require('./files')
const groups = [
  'latin',
  'latin-ext',
  'vietnamese',
  'cyrillic',
  'cyrillic-ext',
  'greek',
  'greek-ext',
  'devanagari',
  'bengali',
  'tamil',
  'telugu',
  'gujarati',
  'thai',
  'kannada',
  'malayalam',
  'gurmukhi',
  'oriya',
  'sinhala',
  'khmer',
  'lao',
]
const segmenter = new Intl.Segmenter('en', { granularity: 'grapheme' })
function typeset(doc) {
  const fonts = new Map(),
    cache = new Map()
  function select(text) {
    if (cache.has(text)) return cache.get(text)
    const fk = require('./assets/fonts.cjs')
    for (const name of groups) {
      if (!fonts.has(name)) {
        const data = fs.readFileSync(
          p.join(__dirname, 'assets', 'Noto-' + name + (groups.indexOf(name) >= 7 ? '.ttf' : '.woff'))
        )
        fonts.set(name, { name, data, face: fk.create(data) })
      }
      const f = fonts.get(name)
      if ([...text].every((ch) => f.face.hasGlyphForCodePoint(ch.codePointAt(0)))) {
        cache.set(text, f)
        return f
      }
    }
    throw Error('This text needs a font unavailable in Studio. Export a PDF from the source app.')
  }
  // Use HarfBuzz advances and mark offsets, including reordering and
  // ligatures. fontkit still provides glyph outlines and PDF subsetting.
  async function embed(font) {
    const options = { subset: true, customName: 'NotoSans-' + font.name }
    if (groups.indexOf(font.name) < 7) return doc.embedFont(font.data, options)
    const hb = await import('./assets/hb/index.mjs')
    const face = new hb.Face(new hb.Blob(Uint8Array.from(font.data).buffer))
    const shaper = new hb.Font(face)
    let last, result
    font.shape = (text) => {
      if (text === last) return result
      const buf = new hb.Buffer()
      buf.addText(text)
      buf.guessSegmentProperties()
      hb.shape(shaper, buf)
      const positions = buf.getGlyphInfosAndPositions()
      const points = [...new Set(positions.map((x) => x.cluster))].sort((a, b) => a - b)
      const ends = new Map(points.map((x, i) => [x, points[i + 1] ?? text.length]))
      const glyphs = positions.map((g) => {
        check(g.codepoint, 'This text contains an unsupported glyph.')
        const chars = [...text.slice(g.cluster, ends.get(g.cluster))].map((s) => s.codePointAt(0))
        const glyph = font.face.getGlyph(g.codepoint, chars)
        if (!glyph.codePoints?.length) glyph.codePoints = chars
        return glyph
      })
      result = { positions, glyphs, width: positions.reduce((n, g) => n + g.xAdvance, 0) }
      last = text
      return result
    }
    font.face.layout = font.shape
    doc.registerFontkit({ create: () => font.face })
    try {
      return await doc.embedFont(font.data, options)
    } finally {
      doc.registerFontkit(require('./assets/fonts.cjs'))
    }
  }
  async function lines(input, size, width) {
    const text = String(input ?? '')
      .normalize('NFC')
      .replace(/\t/g, '    ')
    const output = []
    let line = [],
      used = 0
    doc.registerFontkit(require('./assets/fonts.cjs'))
    const end = () => {
      output.push(line)
      line = []
      used = 0
    }
    // Break at word boundaries where possible, then at complete graphemes.
    for (const token of text.match(/\s+|\S+/gu) || []) {
      const runs = []
      for (const { segment } of segmenter.segment(token)) {
        const font = select(segment)
        if (!font.pdf) font.pdf = await embed(font)
        const last = runs.at(-1)
        if (last?.font === font) last.text += segment
        else runs.push({ font, text: segment })
      }
      const widthOf = (f, s) =>
        f.shape ? (f.shape(s).width * size) / f.face.unitsPerEm : f.pdf.widthOfTextAtSize(s, size)
      const total = runs.reduce((n, r) => n + widthOf(r.font, r.text), 0)
      if (used && used + total > width) end()
      for (const { font, text: value } of runs) {
        const add = (s) => {
          const length = widthOf(font, s)
          if (used && used + length > width) end()
          check(length <= width, 'Text is too wide for the page.')
          line.push({ font, text: s, offset: used })
          used += length
        }
        if (widthOf(font, value) <= width) add(value)
        else for (const { segment } of segmenter.segment(value)) add(segment)
      }
    }
    end()
    return output
  }
  function draw(page, line, x, y, size, color) {
    for (const run of line) {
      if (run.font.shape) {
        const { pdf } = require('./assets/studio.cjs')
        const { font, text } = run
        const positions = font.shape(text).positions
        const ids = font.pdf.encodeText(text).asString()
        check(ids.length === 4 * positions.length)
        const key = page.node.newFontDictionary(font.pdf.name, font.pdf.ref)
        const ratio = size / font.face.unitsPerEm
        let pen = x + run.offset
        page.pushOperators(
          pdf.pushGraphicsState(),
          pdf.PDFOperator.of('BDC', [
            pdf.PDFName.of('Span'),
            doc.context.obj({ ActualText: pdf.PDFHexString.fromText(text) }),
          ]),
          pdf.beginText(),
          pdf.setFillingColor(color || pdf.rgb(0, 0, 0)),
          pdf.setFontAndSize(key, size)
        )
        for (const [i, g] of positions.entries()) {
          page.pushOperators(
            pdf.setTextMatrix(1, 0, 0, 1, pen + ratio * g.xOffset, y + ratio * g.yOffset),
            pdf.showText(pdf.PDFHexString.of(ids.slice(i * 4, i * 4 + 4)))
          )
          pen += g.xAdvance * ratio
        }
        page.pushOperators(pdf.endText(), pdf.PDFOperator.of('EMC'), pdf.popGraphicsState())
        continue
      }
      page.drawText(run.text, { x: x + run.offset, y, size, font: run.font.pdf, ...(color ? { color } : {}) })
    }
  }
  async function single(page, text, x, y, size, width, color) {
    const rows = await lines(text, size, width)
    check(rows.length === 1, 'Shorten the label to fit the available space.')
    draw(page, rows[0], x, y, size, color)
  }
  return { lines, draw, single }
}
module.exports = typeset
